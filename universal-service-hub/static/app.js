(() => {
  "use strict";
  let token = "";
  let projectId = "";
  const $ = (id) => document.getElementById(id);
  const showNotice = (message, isError) => {
    const box = $("notice");
    box.textContent = message;
    box.className = isError ? "notice error" : "notice";
    box.hidden = false;
  };
  const makeNode = (tag, text, className) => {
    const item = document.createElement(tag);
    if (text !== undefined) item.textContent = text;
    if (className) item.className = className;
    return item;
  };
  const api = async (path, method, body) => {
    const headers = {"Authorization": "Bearer " + token};
    if (body !== undefined) headers["Content-Type"] = "application/json";
    const response = await fetch(path, {
      method: method || "GET",
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
      cache: "no-store",
      credentials: "same-origin"
    });
    const data = response.status === 204 ? null : await response.json().catch(() => ({}));
    if (!response.ok) throw new Error((data && data.error) || ("HTTP " + response.status));
    return data;
  };
  const projectPath = () => "/v1/projects/" + encodeURIComponent(projectId) + "/tasks";
  const taskPath = (id, suffix) => projectPath() + "/" + encodeURIComponent(id) + (suffix || "");
  const actionButton = (label, callback, primary) => {
    const button = makeNode("button", label, primary ? "button button-primary" : "button button-quiet");
    button.type = "button";
    button.addEventListener("click", callback);
    return button;
  };
  const renderTask = (task) => {
    const card = makeNode("article", undefined, "task-card");
    const top = makeNode("div", undefined, "task-top");
    const heading = makeNode("div");
    heading.append(makeNode("h3", task.title));
    heading.append(makeNode("div", task.id + " · " + task.attempt_count + "/" + task.max_attempts + " attempts", "task-meta"));
    top.append(heading, makeNode("span", task.status, "pill " + task.status));
    card.append(top);
    if (task.plan && task.plan.summary) card.append(makeNode("p", task.plan.summary, "summary"));
    if (task.failure_code) card.append(makeNode("p", "Blocked / failed: " + task.failure_code, "failure"));

    if (task.prompt) {
      const requestDetails = makeNode("details");
      requestDetails.append(makeNode("summary", "Original task request"));
      requestDetails.append(makeNode("pre", task.prompt));
      card.append(requestDetails);
    }

    if (task.plan) {
      const details = makeNode("details");
      details.append(makeNode("summary", "Structured plan · " + task.plan.steps.length + " steps"));
      details.append(makeNode("pre", JSON.stringify(task.plan, null, 2)));
      card.append(details);
    }
    if (task.approval) {
      card.append(makeNode("p",
        "Latest approval: " + task.approval.decision +
        " · budget ceiling $" + Number(task.approval.budget_usd).toFixed(2) +
        " · maximum billable $0.00",
        "task-meta"));
    }

    const actions = makeNode("div", undefined, "actions");
    if (task.status === "blocked" && !task.plan) {
      actions.append(actionButton("Retry local planning", async () => {
        try {
          await api(taskPath(task.id, "/plan"), "POST", {});
          showNotice("Structured plan persisted. Review it before approving execution.", false);
          await loadTasks();
        } catch (error) { showNotice(error.message, true); }
      }, true));
    }
    if (task.plan && (task.status === "planned" || task.status === "blocked")) {
      const budget = makeNode("input");
      budget.type = "number";
      budget.min = "0.01";
      budget.max = "100000";
      budget.step = "0.01";
      budget.value = "";
      budget.placeholder = "USD ceiling";
      budget.setAttribute("aria-label", "Approved budget ceiling in USD");
      const approve = actionButton("Approve budget", async () => {
        try {
          await api(taskPath(task.id, "/approvals"), "POST", {
            decision: "approved",
            budget_usd: Number(budget.value),
            note: "Owner-approved local non-billable execution"
          });
          showNotice("Positive budget ceiling approval persisted. No spend is authorized by this R0 route.", false);
          await loadTasks();
        } catch (error) { showNotice(error.message, true); }
      }, true);
      const deny = actionButton("Deny execution", async () => {
        try {
          await api(taskPath(task.id, "/approvals"), "POST", {
            decision: "denied",
            budget_usd: 0,
            note: "Owner denied R0 execution"
          });
          showNotice("Execution denied. The task remains unqueued.", false);
          await loadTasks();
        } catch (error) { showNotice(error.message, true); }
      }, false);
      actions.append(budget, approve, deny);
    }
    if (task.status === "approved") {
      actions.append(actionButton("Queue non-billable execution", async () => {
        try {
          await api(taskPath(task.id, "/execute"), "POST", {});
          showNotice("Execution queued. Refresh the ledger to inspect worker state.", false);
          await loadTasks();
        } catch (error) { showNotice(error.message, true); }
      }, true));
    }
    if (task.status === "succeeded") {
      actions.append(actionButton("Read persisted artifact", async () => {
        try {
          const data = await api(taskPath(task.id, "/artifacts"));
          card.querySelectorAll(".artifact").forEach((item) => item.remove());
          (data.items || []).forEach((artifact) => {
            const section = makeNode("section", undefined, "artifact");
            section.append(makeNode("div", "SHA-256 " + artifact.sha256, "task-meta"));
            section.append(makeNode("pre", artifact.content));
            card.append(section);
          });
          showNotice("Artifact content and checksum read back from PostgreSQL.", false);
        } catch (error) { showNotice(error.message, true); }
      }, false));
    }
    actions.append(actionButton("Inspect attempts and events", async () => {
      try {
        const data = await api(taskPath(task.id));
        const details = makeNode("details");
        details.open = true;
        details.append(makeNode("summary", "Persisted execution history"));
        details.append(makeNode("pre", JSON.stringify({
          attempts: data.task.attempts,
          events: data.task.events,
          actual_billable_usd: data.task.actual_billable_usd
        }, null, 2)));
        card.append(details);
      } catch (error) { showNotice(error.message, true); }
    }, false));
    card.append(actions);
    return card;
  };

  const loadTasks = async () => {
    if (!token || !projectId) return;
    const data = await api(projectPath());
    const tasks = data.items || [];
    $("task-list").replaceChildren();
    $("task-count").textContent = tasks.length + " persisted task" + (tasks.length === 1 ? "" : "s");
    if (tasks.length === 0) {
      const empty = makeNode("div", undefined, "empty-state");
      empty.append(makeNode("span", "◎", "empty-symbol"));
      empty.append(makeNode("strong", "No tasks yet"));
      empty.append(makeNode("p", "Create a bounded text task to begin."));
      $("task-list").append(empty);
      return;
    }
    tasks.forEach((task) => $("task-list").append(renderTask(task)));
  };

  $("connect").addEventListener("click", async () => {
    token = $("access-token").value.trim();
    projectId = $("project-id").value.trim();
    if (!token || !projectId) {
      showNotice("Enter a project ID and project owner token.", true);
      return;
    }
    try {
      await loadTasks();
      $("refresh").disabled = false;
      $("create-task").disabled = false;
      showNotice("Connected. The task ledger was loaded from PostgreSQL.", false);
    } catch (error) {
      token = "";
      projectId = "";
      $("refresh").disabled = true;
      $("create-task").disabled = true;
      showNotice(error.message, true);
    }
  });

  $("refresh").addEventListener("click", async () => {
    try {
      await loadTasks();
      showNotice("Task ledger refreshed from PostgreSQL.", false);
    } catch (error) { showNotice(error.message, true); }
  });

  $("create-task").addEventListener("click", async () => {
    try {
      const data = await api(projectPath(), "POST", {
        title: $("task-title").value.trim(),
        prompt: $("task-prompt").value.trim(),
        max_steps: Number($("max-steps").value)
      });
      $("task-title").value = "";
      $("task-prompt").value = "";
      await loadTasks();
      if (data.task.status === "blocked") {
        showNotice("Task stored, but local planning is blocked: " + data.task.failure_code, true);
      } else {
        showNotice("Task and structured plan persisted. Inspect the plan before approving a budget.", false);
      }
    } catch (error) { showNotice(error.message, true); }
  });
})();