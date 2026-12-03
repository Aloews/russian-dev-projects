"""Real Chromium E2E for the project-scoped Development Center."""

from __future__ import annotations

import hashlib
import os
import re
import time
import uuid

from playwright.sync_api import TimeoutError as PlaywrightTimeoutError
from playwright.sync_api import sync_playwright


def required_env(name: str) -> str:
    value = os.environ.get(name, "").strip()
    if not value:
        raise RuntimeError(f"Missing required environment variable: {name}")
    return value


def main() -> None:
    base_url = required_env("USH_E2E_URL").rstrip("/")
    project_id = required_env("USH_E2E_PROJECT")
    owner_token = required_env("USH_E2E_OWNER_TOKEN")
    task_title = f"Chromium E2E task {uuid.uuid4()}"
    artifact_marker = f"USH_E2E_ARTIFACT_{uuid.uuid4().hex}"
    expected_model = os.environ.get("USH_E2E_EXPECTED_MODEL", "").strip()

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(headless=True)
        page = browser.new_page()
        page.set_default_timeout(15_000)
        try:
            response = page.goto(base_url + "/", wait_until="networkidle")
            if response is None or response.status != 200:
                raise RuntimeError("Development Center did not return HTTP 200")
            page.get_by_role("heading", name="Development Center").wait_for()

            page.locator("#token").fill(owner_token)
            page.locator("#project").fill(project_id)
            page.get_by_role("button", name="Load persisted tasks").click()
            page.get_by_text("Authenticated project scope", exact=True).wait_for()

            # Credentials are held in page memory only, never persisted by the UI.
            storage_is_empty = page.evaluate(
                "() => localStorage.length === 0 && sessionStorage.length === 0"
            )
            if not storage_is_empty:
                raise AssertionError("Development Center persisted browser credentials")

            page.locator("#title").fill(task_title)
            page.locator("#description").fill(
                "Create a concise Markdown note and save it as one safe Markdown artifact under artifacts/. "
                f"Include this exact verification marker on its own line: {artifact_marker}. "
                "Do not omit, alter or split the marker."
            )
            page.locator("#criteria").fill(
                f"A Markdown artifact under artifacts/ contains the exact marker {artifact_marker}\n"
                "The artifact can be read back through the authenticated API"
            )
            page.get_by_role(
                "button", name="Create task and generate plan"
            ).click()

            task_card = page.locator("article.task").filter(has_text=task_title)
            task_card.wait_for(state="visible", timeout=30_000)
            task_card.get_by_role("button", name="Approve budget").wait_for(
                state="visible", timeout=30_000
            )
            if expected_model and expected_model not in task_card.inner_text():
                raise AssertionError(
                    f"Expected planner model {expected_model!r} was not shown in the task card"
                )
            task_card.locator(
                'input[aria-label="Positive USD budget ceiling"]'
            ).fill("0.01")
            task_card.get_by_role("button", name="Approve budget").click()
            page.get_by_text(
                "Budget ceiling persisted. No execution or spend was started.",
                exact=True,
            ).wait_for(timeout=15_000)

            deadline = time.monotonic() + 120
            final_status = ""
            while time.monotonic() < deadline:
                page.get_by_role("button", name="Refresh").click()
                task_card = page.locator("article.task").filter(has_text=task_title)
                task_card.wait_for(state="visible", timeout=10_000)
                final_status = task_card.locator(".pill").inner_text().strip()
                if final_status == "succeeded":
                    break
                if final_status == "failed":
                    raise AssertionError("Local worker marked the browser task failed")
                time.sleep(2)

            if final_status != "succeeded":
                raise TimeoutError(
                    "Local worker did not complete the browser-created task within 120s"
                )

            artifact_buttons = task_card.locator("button")
            artifact_button = None
            for index in range(artifact_buttons.count()):
                candidate = artifact_buttons.nth(index)
                if candidate.inner_text().strip().startswith("Open artifacts/"):
                    artifact_button = candidate
                    break
            if artifact_button is None:
                raise AssertionError(
                    "The completed task has no persisted artifact under artifacts/: "
                    + task_card.inner_text()
                )
            # Use the path returned by the worker, then inspect only the newly
            # appended artifact preview. The earlier plan preview includes the
            # requested marker and must never satisfy the artifact assertion.
            artifact_path = artifact_button.inner_text().removeprefix("Open ")
            if not artifact_path.startswith("artifacts/"):
                raise AssertionError(
                    f"Worker returned an artifact outside artifacts/: {artifact_path!r}"
                )
            artifact_pre_count = task_card.locator("pre").count()
            artifact_button.click()
            artifact_pre = task_card.locator("pre").nth(artifact_pre_count)
            artifact_pre.wait_for(state="visible", timeout=15_000)
            # The page's live status message is the authoritative read-back
            # receipt. Scope the locator by ID: the task's plan preview can
            # contain the literal text "SHA-256" and must not create ambiguity.
            message = page.locator("#message")
            page.wait_for_function(
                "() => document.querySelector('#message')?.textContent?.trim().startsWith("
                "'Artifact read from PostgreSQL · SHA-256 ') === true",
                timeout=15_000,
            )
            message_text = message.inner_text()
            digest_match = re.search(r"Artifact read from PostgreSQL · SHA-256 ([0-9a-f]{64})", message_text)
            if digest_match is None:
                raise AssertionError(
                    "The browser did not display the PostgreSQL artifact SHA-256 receipt: "
                    + message_text
                )
            artifact_text = artifact_pre.text_content() or ""
            if artifact_marker not in artifact_text:
                raise AssertionError(
                    "The actual PostgreSQL artifact content did not contain the "
                    f"task-specific marker; artifact path={artifact_path!r}"
                )
            calculated_sha = hashlib.sha256(artifact_text.encode("utf-8")).hexdigest()
            if digest_match.group(1) != calculated_sha:
                raise AssertionError(
                    "The browser artifact SHA-256 did not match the displayed "
                    "PostgreSQL receipt"
                )

            print(
                "Chromium Development Center E2E passed: "
                "owner authentication, task planning, explicit budget approval, "
                "worker completion and PostgreSQL artifact read-back."
            )
        except PlaywrightTimeoutError as error:
            raise RuntimeError(
                f"Development Center browser E2E timed out: {error}"
            ) from error
        finally:
            browser.close()


if __name__ == "__main__":
    main()
