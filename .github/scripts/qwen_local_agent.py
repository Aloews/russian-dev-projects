#!/usr/bin/env python3
"""Bounded local Qwen fallback for Product Factory. Emits a validated patch; never commits or publishes."""
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(os.environ.get("TARGET_WORKDIR", "target")).resolve()
MODEL = os.environ.get("OLLAMA_MODEL", "qwen2.5-coder:3b")
OLLAMA_URL = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434/api/chat")
MAX_FILES = 6
MAX_CONTEXT_CHARS = 9000
MAX_FILE_CHARS = 3500
SOURCE_SUFFIXES = (
    ".rs", ".py", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs",
    ".go", ".java", ".kt", ".swift", ".cs", ".rb", ".php",
    ".vue", ".svelte", ".html", ".css", ".scss", ".sql",
    ".md", ".mdx", ".yaml", ".yml", ".toml",
)
PROTECTED_DIRS = {
    ".git", ".github", ".claude", ".next", ".venv", "node_modules",
    "vendor", "dist", "build", "coverage", "target", "migrations",
}
PROTECTED_NAMES = {
    "package.json", "package-lock.json", "pnpm-lock.yaml", "yarn.lock",
    "cargo.toml", "cargo.lock", "pyproject.toml", "poetry.lock",
    "requirements.txt", "dockerfile", "docker-compose.yml",
    "makefile", "justfile",
}

def git(*args, check=True, input_text=None):
    return subprocess.run(
        ["git", *args], cwd=ROOT, check=check, text=True,
        input=input_text, stdout=subprocess.PIPE, stderr=subprocess.PIPE
    )

def allowed(path, tracked):
    path = path.replace("\\", "/")
    if (
        path.startswith("/")
        or re.match(r"^[A-Za-z]:", path)
        or any(ord(char) < 32 or ord(char) == 127 for char in path)
        or any(part in (".", "..") for part in path.split("/"))
    ):
        return False
    prefixes = [
        item.strip().strip("/")
        for item in os.environ.get("ALLOWED_PREFIXES", "").split(";")
        if item.strip()
    ]
    if prefixes and not any(path == prefix or path.startswith(prefix + "/") for prefix in prefixes):
        return False
    low = path.lower()
    parts = low.split("/")
    if any(part in PROTECTED_DIRS for part in parts):
        return False
    name = parts[-1]
    if name in PROTECTED_NAMES or name.endswith((".lock", ".min.js", ".map", ".pem", ".key", ".p12", ".pfx")):
        return False
    if any(x in low for x in (".env", "credentials", "service-account", "secret", "private-key")):
        return False
    if name.startswith(".") and name not in {".gitignore", ".dockerignore"}:
        return False
    return Path(name).suffix.lower() in SOURCE_SUFFIXES

def read_text(path):
    try:
        p = ROOT / path
        root = ROOT.resolve()
        if not p.resolve().is_relative_to(root) or any(
            (ROOT / Path(*Path(path).parts[:index])).is_symlink()
            for index in range(1, len(Path(path).parts))
        ):
            return ""
        if p.is_symlink() or not p.is_file() or p.stat().st_size > 100000:
            return ""
        return p.read_text(encoding="utf-8")[:MAX_FILE_CHARS]
    except (OSError, UnicodeError, RuntimeError):
        return ""

def scrub(text):
    text = re.sub(r"(?i)(bearer\s+)[A-Za-z0-9._~-]{12,}", r"\1[REDACTED]", text)
    text = re.sub(r"(?i)((?:api[_-]?key|token|password|secret)\s*[:=]\s*)['\"]?[^\s'\"]{8,}", r"\1[REDACTED]", text)
    return text

def read_context(path, tokens):
    """Read bounded, task-relevant windows from large files without losing late-file code."""
    try:
        p = ROOT / path
        root = ROOT.resolve()
        if not p.resolve().is_relative_to(root) or any(
            (ROOT / Path(*Path(path).parts[:index])).is_symlink()
            for index in range(1, len(Path(path).parts))
        ):
            return ""
        if p.is_symlink() or not p.is_file() or p.stat().st_size > 100000:
            return ""
        content = p.read_text(encoding="utf-8")
    except (OSError, UnicodeError, RuntimeError):
        return ""
    if len(content) <= MAX_FILE_CHARS:
        return content

    stop = {
        "about", "after", "also", "and", "are", "before", "between", "from",
        "into", "only", "that", "them", "then", "this", "with", "without",
        "must", "should", "would", "could", "have", "will", "when", "where",
        "what", "which", "their", "there", "they", "your", "existing",
        "preserve", "implement", "implementation", "current", "actual",
    }
    terms = {token for token in tokens if len(token) >= 4 and token not in stop}
    if terms.intersection({"page", "dashboard", "root", "control-center"}):
        terms.update({"router", "route", "html", "intoresponse", "healthz", "readyz"})
    if terms.intersection({"endpoint", "api", "http", "handler"}):
        terms.update({"router", "route", "get(", "post(", "put("})

    lines = content.splitlines()
    ranked = []
    for index, line in enumerate(lines):
        lowered = line.lower()
        score = sum(3 for term in terms if term in lowered)
        if score:
            ranked.append((score, index))
    if not ranked:
        return content[:MAX_FILE_CHARS]

    ranked.sort(key=lambda item: (-item[0], item[1]))
    windows = [(0, min(18, len(lines) - 1))]
    for _, index in ranked[:12]:
        windows.append((max(0, index - 4), min(len(lines) - 1, index + 5)))
    windows.sort()
    merged = []
    for start, end in windows:
        if merged and start <= merged[-1][1] + 1:
            merged[-1] = (merged[-1][0], max(merged[-1][1], end))
        else:
            merged.append((start, end))

    chunks = []
    total = 0
    for start, end in merged:
        excerpt = "".join(
            f"{line_number}: {lines[line_number - 1]}\n"
            for line_number in range(start + 1, end + 2)
        )
        marker = f"... lines {start + 1}-{end + 1} ...\n"
        chunk = marker + excerpt
        if total + len(chunk) > MAX_FILE_CHARS:
            continue
        chunks.append(chunk)
        total += len(chunk)
    return "\n".join(chunks) if chunks else content[:MAX_FILE_CHARS]


def make_context(task, tracked):
    tokens = set(re.findall(r"[a-zA-Z0-9_/-]{3,}", task.lower()))
    preferred = ["universal-service-hub/AGENTS.md", "universal-service-hub/docs/MAP.md", "AGENTS.md", "README.md"]
    candidates = [path for path in preferred if path in tracked]
    ranked = []
    tracked_set = set(tracked)
    for path in tracked:
        if not allowed(path, tracked_set) or path in candidates:
            continue
        body = read_context(path, tokens)
        if not body:
            continue
        score = sum(4 for token in tokens if token in path.lower())
        score += sum(1 for token in tokens if token in body[:MAX_FILE_CHARS].lower())
        if score:
            ranked.append((score, path))
    ranked.sort(key=lambda item: (-item[0], item[1]))
    chosen = candidates + [path for _, path in ranked[:10]]
    chunks = []
    total = 0
    for path in chosen:
        body = read_text(path)[:1200] if path in candidates else read_context(path, tokens)
        if not body:
            continue
        chunk = f"\n--- FILE: {path} ---\n{scrub(body)}\n"
        if total + len(chunk) > MAX_CONTEXT_CHARS:
            continue
        chunks.append(chunk)
        total += len(chunk)
    verification = read_text("PRODUCT_FACTORY_VERIFICATION.md")
    if verification:
        evidence = "\n--- FAILED VERIFICATION EVIDENCE ---\n" + scrub(verification[:4000])
        if total + len(evidence) <= MAX_CONTEXT_CHARS:
            chunks.append(evidence)
    return "\n".join(chunks)

EDIT_SCHEMA = {
    "type": "object",
    "properties": {
        "review": {"type": "string", "minLength": 1, "maxLength": 7000},
        "edits": {
            "type": "array",
            "minItems": 1,
            "maxItems": MAX_FILES,
            "items": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "minLength": 1, "maxLength": 240},
                    "old": {"type": "string", "maxLength": 6000},
                    "new": {"type": "string", "minLength": 1, "maxLength": 12000},
                    "before": {"type": "string", "maxLength": 3000},
                    "after": {"type": "string", "maxLength": 3000},
                },
                "required": ["path", "old", "new"],
                "additionalProperties": False,
            },
        },
    },
    "required": ["review", "edits"],
    "additionalProperties": False,
}

def rejected_existing_file_context(answer, task=""):
    """Return bounded, task-relevant source windows for a rejected existing-file edit."""
    try:
        payload = json.loads(answer)
    except (TypeError, json.JSONDecodeError):
        return ""
    tokens = set(re.findall(r"[a-zA-Z0-9_/-]{3,}", task.lower()))
    sections = []
    edits = payload.get("edits", []) if isinstance(payload, dict) else []
    for edit in edits:
        if not isinstance(edit, dict):
            continue
        path = edit.get("path")
        old = edit.get("old")
        before, after = edit.get("before", ""), edit.get("after", "")
        if (
            not isinstance(path, str)
            or not allowed(path, set())
            or not isinstance(old, str)
            or not isinstance(before, str)
            or not isinstance(after, str)
        ):
            continue
        path = path.replace("\\", "/")
        target = ROOT / path
        try:
            resolved = target.resolve()
            parent_symlink = any(
                (ROOT / Path(*Path(path).parts[:index])).is_symlink()
                for index in range(1, len(Path(path).parts))
            )
            if not resolved.is_relative_to(ROOT.resolve()) or parent_symlink or target.is_symlink() or not target.is_file():
                continue
            current = target.read_text(encoding="utf-8")
        except (OSError, UnicodeError, RuntimeError):
            continue

        occurrences = current.count(old) if old else 0
        if old and occurrences == 1:
            continue

        if old == "":
            anchor = before + after
            anchor_occurrences = current.count(anchor) if anchor else 0
            if (before or after) and anchor_occurrences == 1:
                continue
            if not before and not after:
                reason = "An insertion into an existing file needs a non-empty exact before/after anchor."
            elif anchor_occurrences == 0:
                reason = "The insertion anchor does not occur in this file."
            else:
                reason = f"The insertion anchor occurs {anchor_occurrences} times; add more exact before/after context."
            excerpt = read_context(path, tokens)
        elif occurrences == 0:
            reason = "The proposed old text does not occur in this file."
            excerpt = read_context(path, tokens)
        else:
            reason = f"The proposed old text occurs {occurrences} times; choose a unique, more specific snippet."
            positions = [match.start() for match in re.finditer(re.escape(old), current)][:4]
            pieces = []
            for position in positions:
                start = max(0, position - 1200)
                end = min(len(current), position + len(old) + 1200)
                pieces.append(current[start:end])
            excerpt = "\n[... occurrence context ...]\n".join(pieces)

        if not excerpt:
            excerpt = current[:4000] + "\n[FILE CONTENT TRUNCATED; use task-relevant line windows]\n"
        sections.append(
            "\n--- EXISTING FILE CONFLICT: " + path + " ---\n"
            + reason + "\n"
            + scrub(excerpt[:MAX_FILE_CHARS])
        )
    return "\n".join(sections)


def runtime_edit_schema():
    """Require insertion anchors for the Hub runner without changing Product Factory defaults."""
    schema = json.loads(json.dumps(EDIT_SCHEMA))
    strict = os.environ.get("QWEN_REQUIRE_EXACT_CONTEXT", "").strip().lower() in {"1", "true", "yes"}
    if strict:
        schema["properties"]["edits"]["items"]["required"] = [
            "path", "old", "new", "before", "after"
        ]
    return schema


def apply_edits(edits, tracked):
    if not isinstance(edits, list) or not edits or len(edits) > MAX_FILES:
        raise ValueError("model returned no edits or exceeded the edit limit")
    staged = {}
    for edit in edits:
        if not isinstance(edit, dict):
            raise ValueError("edit item is not an object")
        path, old, new = edit.get("path"), edit.get("old"), edit.get("new")
        before, after = edit.get("before", ""), edit.get("after", "")
        if not isinstance(path, str) or not isinstance(old, str) or not isinstance(new, str) or not new:
            raise ValueError("edit is missing path, old or new text")
        if not isinstance(before, str) or not isinstance(after, str):
            raise ValueError("edit before/after context must be text")
        if len(before) > 3000 or len(after) > 3000:
            raise ValueError("edit context exceeds safe text limits")
        if not allowed(path, tracked):
            raise ValueError("edit path is outside the source allowlist")
        path = path.replace("\\", "/")
        target = ROOT / path
        try:
            resolved_target = target.resolve()
        except (OSError, RuntimeError) as exc:
            raise ValueError("edit path cannot be safely resolved") from exc
        if not resolved_target.is_relative_to(ROOT.resolve()):
            raise ValueError("edit path resolves outside the target repository")
        if target.is_symlink() or any(
            (ROOT / Path(*Path(path).parts[:index])).is_symlink()
            for index in range(1, len(Path(path).parts))
        ):
            raise ValueError("symbolic-link path components are not permitted")
        if path in staged:
            current = staged[path]
        elif target.exists():
            if not target.is_file() or target.stat().st_size > 100000:
                raise ValueError("existing file is not a bounded regular text file")
            current = target.read_text(encoding="utf-8")
        else:
            current = None
        if old == "":
            if current is None:
                if before or after:
                    raise ValueError("new-file edits cannot include before/after context")
                if path in tracked:
                    raise ValueError("new-file edit collides with a tracked path: " + path)
                current = new
            else:
                if not before and not after:
                    raise ValueError("insertion into an existing file requires an exact before/after anchor")
                anchor = before + after
                occurrences = current.count(anchor) if anchor else 0
                if occurrences != 1:
                    raise ValueError(
                        f"insertion anchor must match exactly once in {path}; found {occurrences}"
                    )
                position = current.index(anchor) + len(before)
                current = current[:position] + new + current[position:]
        else:
            if current is None:
                raise ValueError("update edit targets a missing file")
            occurrences = current.count(old)
            if occurrences == 1:
                current = current.replace(old, new, 1)
            elif before or after:
                needle = before + old + after
                if current.count(needle) != 1:
                    raise ValueError("before/old/after context must match exactly once in " + path)
                position = current.index(needle) + len(before)
                current = current[:position] + new + current[position + len(old):]
            else:
                raise ValueError("old text must match exactly once in " + path + "; add exact before/after context")
        if len(current) > 100000 or "\0" in current:
            raise ValueError("edited file exceeds safe text limits")
        staged[path] = current
    for path, content in staged.items():
        target = ROOT / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")
    return sorted(staged)


def ask_ollama(messages, format_schema=None, max_predict=768, timeout_seconds=900):
    payload = {
        "model": MODEL,
        "stream": False,
        "messages": messages,
        "options": {"temperature": 0.1, "num_ctx": int(os.environ.get("OLLAMA_NUM_CTX", "8192")), "num_predict": max_predict},
    }
    if format_schema is not None:
        payload["format"] = format_schema
    request = urllib.request.Request(
        OLLAMA_URL, data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(request, timeout=timeout_seconds) as response:
        data = json.loads(response.read())
    answer = data.get("message", {}).get("content")
    if not isinstance(answer, str) or not answer.strip():
        raise ValueError("Qwen returned an empty or invalid response")
    return answer


def write_self_check(task, review_text, tracked):
    """Write the model self-check only to an explicitly allowed, non-symlink path."""
    relative = os.environ.get(
        "QWEN_REVIEW_PATH", "docs/PRODUCT_FACTORY_QWEN_REVIEW.md"
    ).replace("\\", "/")
    if Path(relative).is_absolute() or not allowed(relative, tracked):
        raise ValueError("Qwen self-check path is outside the configured allowlist")
    destination = ROOT / relative
    cursor = ROOT
    for part in Path(relative).parts[:-1]:
        cursor = cursor / part
        if cursor.is_symlink():
            raise ValueError("Qwen self-check path contains a symlinked parent")
    if destination.is_symlink():
        raise ValueError("Qwen self-check destination is a symlink")
    resolved = destination.resolve()
    if not resolved.is_relative_to(ROOT.resolve()):
        raise ValueError("Qwen self-check path escapes the target repository")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(
        f"# {MODEL} implementation self-check (not an independent review)\n\n"
        + "OBJECTIVE: " + task + "\n\n"
        + review_text[:7000] + "\n",
        encoding="utf-8",
    )
    return relative


def main():
    if not ROOT.is_dir() or not (ROOT / ".git").exists():
        print("::error::Target working tree is missing.")
        return 2
    tracked = git("ls-files").stdout.splitlines()
    task = os.environ.get("OBJECTIVE", "Complete the highest-priority bounded, testable product increment.")
    verification = read_text("PRODUCT_FACTORY_VERIFICATION.md")
    if verification:
        task += "\n\nRepair the actual failures listed in PRODUCT_FACTORY_VERIFICATION.md. Preserve all checks."
    skill_path = os.environ.get("CAVEMAN_SKILL_PATH", "")
    skill = ""
    if skill_path:
        try:
            skill = Path(skill_path).read_text(encoding="utf-8")[:1000]
        except (OSError, UnicodeError):
            print("::error::Pinned Caveman skill could not be loaded.")
            return 2
    context = make_context(task, tracked)
    if not context.strip():
        print("::error::No safe source context found for Qwen.")
        return 2
    system = (
        "You are a cautious, product-agnostic local coding fallback for any software product. "
        "Inspect the provided project evidence and project map; infer the actual stack and product domain from files, then choose one small, complete, testable increment that changes user-facing or runtime behavior. "
        "Implement it in application source and regression tests; report-only, documentation-only, config-only, and comment-only edits are prohibited. "
        "The review/report field is for findings only and is NOT an edit target. Never add or modify Markdown documentation as a substitute for implementation. "
        "Return only JSON matching the supplied schema, with an edits array of exact path/old/new replacements. "
        "Include application source edits and tests when the objective is behavior-changing. "
        "For replacement edits, old must be an exact unique snippet copied from the provided file. For insertion into an existing file, set old to empty and provide a non-empty unique exact before/after anchor; new is inserted between those anchors. "
        "If old occurs more than once, include exact adjacent before and/or after context so before+old+after matches once. "
        "Never edit README.md unless the objective explicitly requires changing README content; do not use generic headings or repeated paragraphs as old snippets. "
        "For a genuinely new file only, old must be empty, before and after must be empty, and new must contain the complete file. "
        "Never return a unified diff, markdown fence or explanation. "
        "Never invent live data, credentials, legal approvals, customers, property inventory or tests. "
        "Do not edit workflows, action definitions, dependency manifests, lockfiles, credentials, deployment files, "
        "production secrets, infrastructure definitions or database migrations. Add tests for behavior changes. "
        "Do not weaken or delete tests. Keep changes minimal. No extra keys or explanations."
    )
    reality_path = os.environ.get("REALITY_FIRST_SKILL_PATH", "")
    if reality_path:
        try:
            reality_skill = Path(reality_path).read_text(encoding="utf-8")[:2000]
        except (OSError, UnicodeError):
            print("::error::Reality-First Business skill could not be loaded.")
            return 2
        system += "\n\nApply this Reality-First Business skill as a hard execution standard:\n" + reality_skill
    contract_path = os.environ.get("PRODUCT_FACTORY_CONTRACT_PATH", "")
    if not contract_path:
        print("::error::Shared Product Factory agent contract path is missing.")
        return 2
    try:
        factory_contract = Path(contract_path).read_text(encoding="utf-8")[:3000]
    except (OSError, UnicodeError):
        print("::error::Shared Product Factory agent contract could not be loaded.")
        return 2
    system += "\n\nApply this shared Product Factory agent contract as mandatory execution policy:\n" + factory_contract
    template_path = os.environ.get("TARGET_AGENTS_TEMPLATE_PATH", "")
    if not template_path:
        print("::error::Target AGENTS.md template path is missing.")
        return 2
    try:
        target_agents_template = Path(template_path).read_text(encoding="utf-8")[:1000]
    except (OSError, UnicodeError):
        print("::error::Target AGENTS.md template could not be loaded.")
        return 2
    system += "\n\nUse this template when onboarding a target project or correcting missing/outdated local agent instructions. Replace every placeholder with verified facts; never copy placeholders into a product repository:\n" + target_agents_template
    if skill:
        system += "\n\nApply this Caveman skill to reduce prose only. Never compress code, paths, identifiers, errors, contracts, negations or tests:\n" + skill
    system += (
        "\n\nYou are one bounded local coding model, not a team of agents. "
        "Inspect the supplied relevant source excerpts and choose one smallest behavior-changing implementation that satisfies the objective. "
        "Check the directly relevant architecture, authorization/privacy risks and regression tests before editing, but do not simulate independent agents. "
        "The 'review' field is an implementation self-check and evidence/unknowns summary, not an independent review or proof of testing. "
        "Use exact unique old snippets for replacements; use old empty with a unique before/after anchor for insertions into existing files; use old empty without anchors only for confirmed new files. "
        "Do not claim tests were run. Return only JSON matching the supplied schema, including both review and edits."
    )
    messages = [
        {"role": "system", "content": system},
        {"role": "user", "content": "OBJECTIVE:\n" + task + "\n\nREPOSITORY EVIDENCE:\n" + context + "\n\nProduce a review report and minimal exact structured edits. For replacements, old must be an exact unique snippet. For insertions into existing files, old must be empty and before/after must uniquely identify the insertion point. For genuinely new files, old must be empty and anchors omitted."},
    ]
    tracked_set = set(tracked)
    validation_error = None
    answer = ""
    for attempt in range(3):
        try:
            if attempt == 0:
                print(
                    f"Starting local inference: model={MODEL}; context={os.environ.get('OLLAMA_NUM_CTX', '8192')}; "
                    "output_budget=1536; timeout=900s",
                    flush=True,
                )
            answer = ask_ollama(
                messages,
                format_schema=runtime_edit_schema(),
                max_predict=2048 if attempt == 0 else 1024,
                timeout_seconds=900 if attempt == 0 else 300,
            )
            response_json = json.loads(answer)
            edits = response_json.get("edits")
            if not isinstance(edits, list) or not edits or any(
                not isinstance(edit, dict) or not isinstance(edit.get("path"), str)
                for edit in edits
            ):
                raise ValueError("Qwen returned malformed or empty edit paths")
            proposed_paths = [edit["path"] for edit in edits]
            source_changes = [
                path for path in proposed_paths
                if Path(path.replace("\\\\", "/")).suffix.lower() not in {".md", ".mdx", ".yaml", ".yml", ".toml"}
            ]
            if not source_changes:
                raise ValueError("Qwen returned documentation-only edits")
            review_text = response_json.get("review")
            if not isinstance(review_text, str) or len(review_text.strip()) < 80 or "timed out" in review_text.lower():
                raise ValueError("Qwen review report is missing or contains an execution error")
            changed_paths = apply_edits(edits, tracked_set)
            if not changed_paths:
                raise ValueError("Qwen returned no source or test edits")
            break
        except (TimeoutError, urllib.error.URLError) as exc:
            print("::error::Qwen inference timed out or could not connect: " + type(exc).__name__ + ": " + str(exc)[:500])
            return 4
        except (KeyError, ValueError, json.JSONDecodeError, OSError, UnicodeError) as exc:
            validation_error = str(exc)[:1000]
            if attempt < 2:
                existing_file_evidence = rejected_existing_file_context(answer, task)
                if "new-file edit targets an existing file" in validation_error:
                    correction = (
                        "CRITICAL: you marked an existing file as a new file. For every existing path, old MUST be a non-empty exact snippet copied from the supplied current file. "
                        "If you cannot identify the intended section, omit that file from edits. Never send old='' for an existing file. "
                        "For repeated snippets, use exact adjacent before/after context. Do not repeat the rejected edit."
                    )
                else:
                    correction = (
                        "Correct the JSON using the conflict evidence. For replacement, old must be an exact unique snippet copied from that file. For insertion into an existing file, set old empty and provide an exact unique before/after anchor. "
                        "Never mark an existing path as a new file. Use old empty with before/after anchors for insertion into an existing file; use old empty without anchors only for a path confirmed absent. Do not overwrite or recreate existing files."
                    )
                messages.extend([
                    {"role": "assistant", "content": answer[:10000]},
                    {"role": "user", "content": (
                        "Your previous JSON edit was rejected: " + validation_error + ". "
                        + correction
                        + existing_file_evidence
                        + "\\nReturn only the corrected JSON schema."
                    )},
                ])
                continue
            print("::error::Local Qwen implementation pass failed validation: " + validation_error)
            return 4
    try:
        review_relative = write_self_check(task, review_text, tracked_set)
    except (OSError, ValueError) as exc:
        print("::error::Local Qwen self-check artifact rejected: " + type(exc).__name__ + ": " + str(exc)[:500])
        return 5
    print("Local Qwen implementation pass completed; independent verification is separate.")
    changed = set(git("diff", "--name-only").stdout.splitlines())
    changed.update(git("ls-files", "--others", "--exclude-standard").stdout.splitlines())
    changed.discard("PRODUCT_FACTORY_VERIFICATION.md")
    changed.discard(review_relative)
    if not changed or any(not allowed(path, tracked_set) for path in changed):
        print("::error::Final patch failed the path allowlist.")
        return 5
    check = git("diff", "--check", check=False)
    if check.returncode:
        print("::error::Whitespace validation failed.")
        print(check.stderr[-1200:])
        return 6
    print("Qwen fallback produced a bounded patch: " + ", ".join(sorted(changed)))
    return 0

if __name__ == "__main__":
    sys.exit(main())
