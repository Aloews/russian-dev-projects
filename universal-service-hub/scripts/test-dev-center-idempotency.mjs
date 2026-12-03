import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

class Element {
  constructor(id = "") {
    this.id = id;
    this.value = "";
    this.textContent = "";
    this.className = "";
    this.style = {};
    this.disabled = false;
    this.listeners = new Map();
    this.children = [];
  }

  addEventListener(name, callback) {
    this.listeners.set(name, callback);
  }

  append(...items) {
    this.children.push(...items);
  }

  replaceChildren(...items) {
    this.children = [...items];
  }

  setAttribute() {}

  click() {
    if (this.disabled) return Promise.resolve();
    return this.listeners.get("click")?.() ?? Promise.resolve();
  }
}

const html = readFileSync(new URL("../src/dev_center.html", import.meta.url), "utf8");
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
assert.equal(scripts.length, 1, "Development Center must contain exactly one script");

const elements = new Map();
const createdElements = [];
const getElement = (id) => {
  if (!elements.has(id)) elements.set(id, new Element(id));
  return elements.get(id);
};

for (const [id, value] of [
  ["token", "owner-token"],
  ["project", "r0-project"],
  ["title", "A bounded task"],
  ["description", "Generate one deterministic document"],
  ["criteria", "The document is stored\nThe document can be read back"],
]) {
  getElement(id).value = value;
}

const createKeys = [];
let createCalls = 0;
let randomCounter = 0;
let firstCreateAttempt = true;
let showArtifacts = false;
let artifactReadCount = 0;

const persistedTask = {
  id: "task-1",
  project_id: "r0-project",
  title: "A completed task",
  description: "A persisted result",
  acceptance_criteria: ["The artifact is stored"],
  status: "succeeded",
  plan: {
    summary: "A bounded plan",
    model: "qwen2.5-coder:1.5b",
    steps: [{ id: "write", title: "Write artifact", status: "succeeded", result_summary: "Done" }],
  },
  budget: { approved_at: "2026-12-03T00:00:00Z", max_spend_micros: 1000000, currency: "USD" },
  actual_cost_micros: 0,
  execution_summary: "The result is persisted.",
  artifacts: [{ id: "artifact-1", path: "artifacts/result.md" }],
};

async function fetchStub(path, options = {}) {
  const method = options.method ?? "GET";
  if (method === "POST" && path === "/v1/projects/r0-project/tasks") {
    createCalls += 1;
    const body = JSON.parse(options.body);
    createKeys.push(body.idempotency_key);
    if (firstCreateAttempt) {
      firstCreateAttempt = false;
      throw new Error("simulated network interruption after request dispatch");
    }
    return {
      ok: true,
      status: 200,
      json: async () => ({ id: "task-1", project_id: "r0-project", status: "draft" }),
    };
  }
  if (method === "POST" && path.endsWith("/plan")) {
    return {
      ok: true,
      status: 200,
      json: async () => ({ id: "task-1", project_id: "r0-project", status: "planned" }),
    };
  }
  if (method === "GET" && path === "/v1/projects/r0-project/tasks") {
    return { ok: true, status: 200, json: async () => (showArtifacts ? [persistedTask] : []) };
  }
  if (method === "GET" && path === "/v1/projects/r0-project/tasks/task-1/artifacts/artifact-1") {
    artifactReadCount += 1;
    return {
      ok: true,
      status: 200,
      json: async () => ({
        id: "artifact-1",
        path: "artifacts/result.md",
        content_type: "text/markdown",
        content: "# Persisted result\\n\\nRead back from PostgreSQL.",
        sha256: "abc123",
      }),
    };
  }
  throw new Error("Unexpected request: " + method + " " + path);
}

const context = {
  document: {
    getElementById: getElement,
    createElement: (tag) => {
      const element = new Element(tag);
      createdElements.push(element);
      return element;
    },
  },
  fetch: fetchStub,
  crypto: {
    randomUUID: () => "idempotency-" + (++randomCounter),
  },
  encodeURIComponent,
  JSON,
  Map,
  Error,
  Number,
  String,
  Math,
  console,
};
runInNewContext(scripts[0][1], context, { timeout: 2_000 });

const createButton = getElement("create");
const newTaskButton = getElement("new-task");

const firstAttempt = createButton.click();
assert.equal(createButton.disabled, true, "Create button must disable immediately");
await createButton.click();
assert.equal(createCalls, 1, "A double click must not dispatch a second create request");
await firstAttempt;
assert.equal(createButton.disabled, false, "Create button must re-enable after network failure");
assert.equal(createCalls, 1);

await createButton.click();
assert.equal(createCalls, 2, "Retry after uncertain network outcome must reuse the pending create");
assert.equal(createKeys[0], createKeys[1], "Retry must reuse the same idempotency key");

await createButton.click();
assert.equal(createCalls, 2, "A confirmed task must be reused for plan retry, not duplicated");

await newTaskButton.click();
for (const [id, value] of [
  ["title", "A bounded task"],
  ["description", "Generate one deterministic document"],
  ["criteria", "The document is stored\nThe document can be read back"],
]) {
  getElement(id).value = value;
}
await createButton.click();
assert.equal(createCalls, 3, "Explicit new-task reset must allow an intentional duplicate");
assert.notEqual(createKeys[2], createKeys[1], "A deliberately new task must get a fresh idempotency key");

showArtifacts = true;
await getElement("load").click();
const collect = (element) => [element, ...element.children.flatMap(collect)];
const openArtifact = collect(getElement("tasks")).find((element) => element.textContent === "Open artifacts/result.md");
assert.ok(openArtifact, "Reloaded tasks must render the persisted artifact link");
await openArtifact.click();
assert.equal(artifactReadCount, 1, "Opening the artifact must request its persisted content");
assert.ok(
  createdElements.some((element) => element.id === "pre" && element.textContent.includes("Read back from PostgreSQL")),
  "The artifact content must be rendered after an authenticated API read",
);
assert.match(getElement("message").textContent, /SHA-256 abc123/);

console.log("Development Center retry, artifact read-back and rendering tests passed.");
