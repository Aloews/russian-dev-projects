from __future__ import annotations

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("qwen_local_agent.py")
SPEC = importlib.util.spec_from_file_location("qwen_local_agent", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
agent = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(agent)


class QwenEditSafetyTests(unittest.TestCase):
    def test_source_file_is_allowed(self):
        self.assertTrue(agent.allowed("src/main.py", {"src/main.py"}))

    def test_path_traversal_is_rejected(self):
        self.assertFalse(agent.allowed("src/../.env", set()))
        self.assertFalse(agent.allowed("C:/outside/main.py", set()))
        self.assertFalse(agent.allowed("src/main.py\nother.py", set()))
        self.assertFalse(agent.allowed("src/main.py\x7fother.py", set()))

    def test_configured_prefix_limits_local_agent_to_target_project(self):
        from unittest.mock import patch

        with patch.dict("os.environ", {"ALLOWED_PREFIXES": "universal-service-hub"}):
            self.assertTrue(agent.allowed("universal-service-hub/src/main.rs", set()))
            self.assertTrue(agent.allowed("universal-service-hub/tests/test_runtime.rs", set()))
            self.assertFalse(agent.allowed("sherlock-scholes/src/main.rs", set()))
            self.assertFalse(agent.allowed(".github/workflows/release.yml", set()))

    def test_credentials_and_workflows_are_rejected(self):
        self.assertFalse(agent.allowed(".github/workflows/release.yml", set()))
        self.assertFalse(agent.allowed("src/credentials.py", set()))
        self.assertFalse(agent.allowed("src/.env", set()))

    def test_dependency_manifests_and_migrations_are_rejected(self):
        self.assertFalse(agent.allowed("package.json", set()))
        self.assertFalse(agent.allowed("migrations/0001_schema.sql", set()))

    def test_exact_unique_replacement_is_applied(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.py"
                source.parent.mkdir(parents=True)
                source.write_text("VALUE = 1\n", encoding="utf-8")
                changed = agent.apply_edits(
                    [{"path": "src/main.py", "old": "VALUE = 1", "new": "VALUE = 2"}],
                    {"src/main.py"},
                )
                self.assertEqual(changed, ["src/main.py"])
                self.assertEqual(source.read_text(encoding="utf-8"), "VALUE = 2\n")
            finally:
                agent.ROOT = previous_root

    def test_new_file_conflict_context_includes_existing_file(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.py"
                source.parent.mkdir(parents=True)
                source.write_text("VALUE = 1\n", encoding="utf-8")
                answer = json.dumps({
                    "edits": [{"path": "src/main.py", "old": "", "new": "VALUE = 2\n"}]
                })
                context = agent.rejected_existing_file_context(answer)
                self.assertIn("EXISTING FILE CONFLICT", context)
                self.assertIn("VALUE = 1", context)
            finally:
                agent.ROOT = previous_root


    def test_ambiguous_replacement_context_includes_existing_file(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "README.md"
                source.write_text("# Product\\n\\nA paragraph.\\n\\nA paragraph.\\n", encoding="utf-8")
                answer = json.dumps({
                    "edits": [{"path": "README.md", "old": "A paragraph.", "new": "A revised paragraph."}]
                })
                context = agent.rejected_existing_file_context(answer)
                self.assertIn("EXISTING FILE CONFLICT", context)
                self.assertIn("occurs 2 times", context)
                self.assertIn("A paragraph.", context)
            finally:
                agent.ROOT = previous_root

    def test_missing_replacement_context_includes_existing_file(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "README.md"
                source.write_text("# Product\\n\\nActual content.\\n", encoding="utf-8")
                answer = json.dumps({
                    "edits": [{"path": "README.md", "old": "Not in file", "new": "Replacement"}]
                })
                context = agent.rejected_existing_file_context(answer)
                self.assertIn("does not occur", context)
                self.assertIn("Actual content.", context)
            finally:
                agent.ROOT = previous_root

    def test_symlink_parent_cannot_escape_repository(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as outside:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                (agent.ROOT / "src").mkdir()
                (agent.ROOT / "src/escape").symlink_to(Path(outside), target_is_directory=True)
                with self.assertRaises(ValueError):
                    agent.apply_edits(
                        [{"path": "src/escape/pwn.py", "old": "", "new": "VALUE = 1\n"}],
                        set(),
                    )
                self.assertFalse((Path(outside) / "pwn.py").exists())
            finally:
                agent.ROOT = previous_root


    def test_contextual_replacement_disambiguates_repeated_snippet(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "README.md"
                source.write_text("# First\\nA paragraph.\\n# Second\\nA paragraph.\\n", encoding="utf-8")
                changed = agent.apply_edits(
                    [{"path": "README.md", "old": "A paragraph.", "new": "Updated.", "before": "# Second\\n"}],
                    {"README.md"},
                )
                self.assertEqual(changed, ["README.md"])
                self.assertEqual(source.read_text(encoding="utf-8"), "# First\\nA paragraph.\\n# Second\\nUpdated.\\n")
            finally:
                agent.ROOT = previous_root

    def test_contextual_replacement_rejects_ambiguous_context(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "README.md"
                source.write_text("# First\\nA paragraph.\\n# Second\\nA paragraph.\\n", encoding="utf-8")
                with self.assertRaises(ValueError):
                    agent.apply_edits(
                        [{"path": "README.md", "old": "A paragraph.", "new": "Updated.", "before": "# Missing\\n"}],
                        {"README.md"},
                    )
            finally:
                agent.ROOT = previous_root


    def test_symlink_parent_cannot_redirect_into_protected_repository_path(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                protected = agent.ROOT / ".github/workflows"
                protected.mkdir(parents=True)
                (agent.ROOT / "src").mkdir()
                (agent.ROOT / "src/link").symlink_to(protected, target_is_directory=True)
                with self.assertRaises(ValueError):
                    agent.apply_edits(
                        [{"path": "src/link/release.yml", "old": "", "new": "name: unsafe\\n"}],
                        set(),
                    )
                self.assertFalse((protected / "release.yml").exists())
            finally:
                agent.ROOT = previous_root

    def test_read_context_includes_relevant_late_file_windows(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.rs"
                source.parent.mkdir(parents=True)
                lines = [f"// unrelated filler line {index} " + ("x" * 70) + "\n" for index in range(1, 150)]
                lines[119] = 'let app = Router::new().route("/", get(index));\n'
                lines[124] = '    .route("/healthz", get(healthz));\n'
                source.write_text("".join(lines), encoding="utf-8")
                context = agent.read_context("src/main.rs", {"root", "page"})
                self.assertIn("Router::new()", context)
                self.assertIn('.route("/", get(index))', context)
                self.assertIn('.route("/healthz", get(healthz))', context)
                self.assertIn("1:", context)
            finally:
                agent.ROOT = previous_root

    def test_read_context_does_not_follow_symlinked_parent(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                protected = agent.ROOT / ".github/workflows"
                protected.mkdir(parents=True)
                (protected / "secret.py").write_text("SECRET = 'do-not-read'\\n", encoding="utf-8")
                (agent.ROOT / "src").mkdir()
                (agent.ROOT / "src/link").symlink_to(protected, target_is_directory=True)
                self.assertEqual(agent.read_text("src/link/secret.py"), "")
                self.assertEqual(agent.read_context("src/link/secret.py", {"secret"}), "")
            finally:
                agent.ROOT = previous_root


    def test_symlink_loop_fails_closed_without_crashing(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                (agent.ROOT / "src").mkdir()
                (agent.ROOT / "src/loop").symlink_to("loop")
                self.assertEqual(agent.read_text("src/loop/file.py"), "")
                with self.assertRaises(ValueError):
                    agent.apply_edits(
                        [{"path": "src/loop/file.py", "old": "", "new": "VALUE = 1\\n"}],
                        set(),
                    )
            finally:
                agent.ROOT = previous_root


    def test_windows_separator_cannot_bypass_symlink_parent_guard(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                protected = agent.ROOT / ".github/workflows"
                protected.mkdir(parents=True)
                (agent.ROOT / "src").mkdir()
                (agent.ROOT / "src/link").symlink_to(protected, target_is_directory=True)
                with self.assertRaises(ValueError):
                    agent.apply_edits(
                        [{"path": "src\\\\link\\\\release.yml", "old": "", "new": "name: unsafe\\n"}],
                        set(),
                    )
            finally:
                agent.ROOT = previous_root

    def test_insert_into_existing_file_at_unique_anchor(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.rs"
                source.parent.mkdir(parents=True)
                source.write_text(
                    'fn routes() {\n'
                    '    Router::new()\n'
                    '        .route("/healthz", get(healthz))\n'
                    '}\n',
                    encoding="utf-8",
                )
                changed = agent.apply_edits(
                    [{
                        "path": "src/main.rs",
                        "old": "",
                        "new": '        .route("/", get(index))\n',
                        "before": "    Router::new()\n",
                        "after": '        .route("/healthz"',
                    }],
                    {"src/main.rs"},
                )
                self.assertEqual(changed, ["src/main.rs"])
                self.assertEqual(
                    source.read_text(encoding="utf-8"),
                    'fn routes() {\n'
                    '    Router::new()\n'
                    '        .route("/", get(index))\n'
                    '        .route("/healthz", get(healthz))\n'
                    '}\n',
                )
            finally:
                agent.ROOT = previous_root

    def test_existing_file_insertion_rejects_missing_or_ambiguous_anchor(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.rs"
                source.parent.mkdir(parents=True)
                source.write_text("START\nEND\nSTART\nEND\n", encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "insertion anchor must match exactly once"):
                    agent.apply_edits(
                        [{
                            "path": "src/main.rs",
                            "old": "",
                            "new": "inserted\n",
                            "before": "START\n",
                            "after": "END\n",
                        }],
                        {"src/main.rs"},
                    )
                with self.assertRaisesRegex(ValueError, "requires an exact before/after anchor"):
                    agent.apply_edits(
                        [{"path": "src/main.rs", "old": "", "new": "inserted\n"}],
                        {"src/main.rs"},
                    )
                self.assertEqual(source.read_text(encoding="utf-8"), "START\nEND\nSTART\nEND\n")
            finally:
                agent.ROOT = previous_root

    def test_missing_old_snippet_retry_context_includes_late_router_lines(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.rs"
                source.parent.mkdir(parents=True)
                lines = [f"// unrelated filler line {index} " + ("x" * 70) + "\n" for index in range(1, 150)]
                lines[119] = 'let app = Router::new().route("/", get(index));\n'
                lines[124] = '    .route("/healthz", get(healthz));\n'
                source.write_text("".join(lines), encoding="utf-8")
                answer = json.dumps({
                    "edits": [{
                        "path": "src/main.rs",
                        "old": "A model-invented snippet that is absent",
                        "new": '    .route("/", get(index)),\n',
                    }]
                })
                context = agent.rejected_existing_file_context(answer, "Add a responsive root page at GET /")
                self.assertIn("does not occur in this file", context)
                self.assertIn('Router::new().route("/", get(index))', context)
                self.assertIn('.route("/healthz", get(healthz))', context)
                self.assertNotIn("line 149", context)
            finally:
                agent.ROOT = previous_root

    def test_missing_insertion_anchor_retry_context_includes_late_router_lines(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.rs"
                source.parent.mkdir(parents=True)
                lines = [f"// unrelated filler line {index} " + ("x" * 70) + "\n" for index in range(1, 150)]
                lines[119] = 'let app = Router::new().route("/healthz", get(healthz));\n'
                source.write_text("".join(lines), encoding="utf-8")
                answer = json.dumps({
                    "edits": [{
                        "path": "src/main.rs",
                        "old": "",
                        "new": '    .route("/", get(index)),\n',
                        "before": "A missing insertion anchor\n",
                    }]
                })
                context = agent.rejected_existing_file_context(answer, "Add a responsive root page at GET /")
                self.assertIn("insertion anchor does not occur", context)
                self.assertIn('Router::new().route("/healthz", get(healthz))', context)
            finally:
                agent.ROOT = previous_root

    def test_non_unique_replacement_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                source = agent.ROOT / "src/main.py"
                source.parent.mkdir(parents=True)
                source.write_text("VALUE = 1\nVALUE = 1\n", encoding="utf-8")
                with self.assertRaises(ValueError):
                    agent.apply_edits(
                        [{"path": "src/main.py", "old": "VALUE = 1", "new": "VALUE = 2"}],
                        {"src/main.py"},
                    )
            finally:
                agent.ROOT = previous_root


    def test_strict_anchor_mode_requires_before_and_after_fields(self):
        from unittest.mock import patch

        with patch.dict("os.environ", {"QWEN_REQUIRE_EXACT_CONTEXT": "1"}):
            required = agent.runtime_edit_schema()["properties"]["edits"]["items"]["required"]
        self.assertEqual(required, ["path", "old", "new", "before", "after"])
        with patch.dict("os.environ", {"QWEN_REQUIRE_EXACT_CONTEXT": "0"}):
            default_required = agent.runtime_edit_schema()["properties"]["edits"]["items"]["required"]
        self.assertEqual(default_required, ["path", "old", "new"])

    def test_self_check_uses_configured_allowlisted_path(self):
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                relative = "universal-service-hub/docs/LOCAL_QWEN_SELF_CHECK.md"
                with patch.dict("os.environ", {
                    "ALLOWED_PREFIXES": "universal-service-hub/src;universal-service-hub/docs",
                    "QWEN_REVIEW_PATH": relative,
                }):
                    result = agent.write_self_check("add root page", "Bounded self-check evidence", set())
                self.assertEqual(result, relative)
                report = (agent.ROOT / relative).read_text(encoding="utf-8")
                self.assertIn("not an independent review", report)
                self.assertIn("OBJECTIVE: add root page", report)
            finally:
                agent.ROOT = previous_root

    def test_self_check_rejects_path_outside_allowlist(self):
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as directory:
            previous_root = agent.ROOT
            try:
                agent.ROOT = Path(directory)
                with patch.dict("os.environ", {
                    "ALLOWED_PREFIXES": "universal-service-hub/docs",
                    "QWEN_REVIEW_PATH": "docs/LOCAL_QWEN_SELF_CHECK.md",
                }):
                    with self.assertRaisesRegex(ValueError, "outside the configured allowlist"):
                        agent.write_self_check("task", "self-check", set())
                self.assertFalse((agent.ROOT / "docs/LOCAL_QWEN_SELF_CHECK.md").exists())
            finally:
                agent.ROOT = previous_root



    def test_extract_hub_html_requires_markers_and_truthful_accessible_document(self):
        html = """BEGIN_HTML
<!doctype html><html lang="en"><head><meta name="viewport" content="width=device-width"><style>:focus-visible{outline:2px solid #5366d9}@media(max-width:700px){main{display:block}}</style></head><body><nav aria-label="Workspace">Overview</nav><main><h1>Universal Service Hub</h1><h2>Development Center</h2><p>This workspace is not connected to live data yet</p></main></body></html>
END_HTML"""
        extracted = agent.extract_hub_html(html)
        self.assertIn("Universal Service Hub", extracted)
        self.assertTrue(extracted.lower().startswith("<!doctype html"))

    def test_extract_hub_html_rejects_scripts_external_resources_and_unmarked_output(self):
        base = """<!doctype html><html lang="en"><head><style>:focus-visible{}@media(max-width:700px){}</style></head><body><main aria-label="Workspace"><h1>Universal Service Hub</h1><h2>Development Center</h2><p>This workspace is not connected to live data yet</p></main></body></html>"""
        with self.assertRaisesRegex(ValueError, "exactly one"):
            agent.extract_hub_html(base)
        with self.assertRaisesRegex(ValueError, "prohibited"):
            agent.extract_hub_html("BEGIN_HTML" + base.replace("<main", "<script></script><main") + "END_HTML")
        with self.assertRaisesRegex(ValueError, "external resources"):
            agent.extract_hub_html("BEGIN_HTML" + base.replace("<main", '<main><a href="https://example.com">x</a>') + "END_HTML")

    def _valid_hub_html(self):
        html = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Universal Service Hub — Development Center</title>
<style>
:root{color-scheme:light;--ink:#202234;--muted:#696b7a;--surface:#fff;--line:#e7e5ef;--accent:#5865cf}
*{box-sizing:border-box}
body{margin:0;background:#f5f4f8;color:var(--ink);font:16px/1.5 system-ui,sans-serif}
a{color:inherit;text-decoration:none}
a:focus-visible{outline:2px solid var(--accent);outline-offset:3px}
.shell{display:grid;grid-template-columns:220px minmax(0,1fr) 260px;min-height:100vh;gap:24px;padding:24px}
nav,aside,main{background:var(--surface);border:1px solid var(--line);border-radius:18px;padding:24px}
h1,h2{letter-spacing:-.03em}
p{color:var(--muted)}
@media(max-width:900px){.shell{grid-template-columns:1fr}aside{order:3}}
</style>
</head>
<body>
<div class="shell">
<nav aria-label="Workspace navigation"><h2>Universal Service Hub</h2><a href="#overview">Overview</a><a href="#projects">Projects</a><a href="#tasks">Tasks</a></nav>
<main id="overview" aria-labelledby="page-title"><p>Internal development workspace</p><h1 id="page-title">Development Center</h1><p>This workspace is not connected to live data yet</p><section id="projects"><h2>Projects</h2><p>Project records will appear here after the authenticated workspace API is connected.</p></section><section id="tasks"><h2>Tasks</h2><p>Task execution and durable results are not connected in this shell.</p></section></main>
<aside aria-label="Workspace details"><h2>Workspace details</h2><p>Live project, provider, run and audit information will be loaded from authenticated APIs in a later verified increment.</p></aside>
</div>
</body>
</html>""" + ("<!-- layout spacing -->" * 40)
        return html

    def test_extract_hub_html_accepts_raw_and_marked_truthful_documents(self):
        raw = self._valid_hub_html()
        extracted_raw = agent.extract_hub_html(raw)
        self.assertIn("Universal Service Hub", extracted_raw)
        self.assertTrue(extracted_raw.lower().startswith("<!doctype html"))
        marked = agent.extract_hub_html("BEGIN_HTML\n" + raw + "\nEND_HTML")
        self.assertEqual(marked, extracted_raw)

    def test_extract_hub_html_rejects_incomplete_documents_scripts_and_external_resources(self):
        base = self._valid_hub_html()
        with self.assertRaisesRegex(ValueError, "no complete HTML5"):
            agent.extract_hub_html("This is an explanation, not a document")
        with self.assertRaisesRegex(ValueError, "prohibited"):
            agent.extract_hub_html(base.replace("<main", "<script></script><main"))
        with self.assertRaisesRegex(ValueError, "external resources"):
            agent.extract_hub_html(base.replace("<main", '<main><a href="https://example.com">x</a>'))

    def test_build_hub_page_patch_inserts_handler_route_and_test_once(self):
        html = self._valid_hub_html()
        source = """async fn healthz() -> Json<Value> { Json(json!({"status":"ok"})) }
fn routes() {
        .route("/healthz", get(healthz))
    }
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bearer_parser_accepts_only_long_bearer_tokens() {
    }
}
"""
        updated = agent.build_hub_page_patch(source, html)
        self.assertEqual(updated.count("async fn index()"), 1)
        self.assertEqual(updated.count('.route("/", get(index))'), 1)
        self.assertEqual(updated.count("root_page_has_truthful_development_shell"), 1)
        self.assertLess(updated.index("async fn index()"), updated.index("async fn healthz()"))
        self.assertLess(updated.index('.route("/", get(index))'), updated.index('.route("/healthz"'))
        self.assertIn("This workspace is not connected to live data yet", updated)

    def test_build_hub_page_patch_rejects_ambiguous_or_missing_anchors(self):
        html = self._valid_hub_html()
        source = """async fn healthz() -> Json<Value> { Json(json!({"status":"ok"})) }
fn routes() {
        .route("/healthz", get(healthz))
    }
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bearer_parser_accepts_only_long_bearer_tokens() {
    }
}
"""
        duplicated = source.replace(
            '.route("/healthz", get(healthz))',
            '.route("/healthz", get(healthz))\n        .route("/healthz", get(healthz))',
        )
        with self.assertRaisesRegex(ValueError, "route insertion point"):
            agent.build_hub_page_patch(duplicated, html)
        missing_test_anchor = source.replace(
            "    #[test]\n    fn bearer_parser",
            "    #[test]\n    fn other_test\n    fn bearer_parser",
        )
        with self.assertRaisesRegex(ValueError, "test module insertion anchor"):
            agent.build_hub_page_patch(missing_test_anchor, html)

if __name__ == "__main__":
    unittest.main()
