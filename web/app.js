"use strict";
const $ = id => document.getElementById(id);
const call = (method, ...args) => window.mygo.call(`Settings.${method}`, ...args);
let state = null, editing = "", selectedPath = "", timingDirty = false;
let loginState = null, loginBusy = false;
let mappingsSnapshot = "", queue = Promise.resolve(), resumePending = false;
const icons = new Map();
const timingControls = ["hold-ms", "guard-ms", "timing-apply", "timing-defaults"];
const message = text => { $("message").textContent = text || ""; };
function timingMessage(text, error = false) {
  $("timing-message").textContent = text;
  $("timing-message").classList.toggle("error", error);
}
function setTimingValues(timing) {
  $("hold-ms").value = timing.holdMs;
  $("guard-ms").value = timing.guardMs;
}
function setTimingDisabled(disabled) {
  for (const id of timingControls) $(id).disabled = disabled;
}
function iconFor(path) {
  if (!icons.has(path)) {
    icons.set(path, call("AppIcon", path).catch(() => ""));
  }
  return icons.get(path);
}
function renderMappings(mappings) {
  const snapshot = JSON.stringify(mappings.map(({key, path, name, missing}) => [key, path, name, missing]));
  if (snapshot === mappingsSnapshot) return;
  mappingsSnapshot = snapshot;
  $("count").textContent = mappings.length;
  $("empty").hidden = mappings.length !== 0;
  const list = $("list");
  list.replaceChildren();
  for (const item of mappings) {
    const row = document.createElement("div"); row.className = "row";
    const icon = document.createElement("span"); icon.className = "app-icon"; icon.setAttribute("aria-hidden", "true");
    const fallback = document.createTextNode((item.name || "?").slice(0, 1).toUpperCase()); icon.append(fallback);
    if (!item.missing && item.path) {
      iconFor(item.path).then(src => {
        if (!src || !src.startsWith("data:image/png;base64,") || !icon.isConnected) return;
        const img = document.createElement("img"); img.width = 36; img.height = 36; img.alt = ""; img.src = src;
        img.onload = () => { fallback.remove(); icon.classList.add("loaded"); };
        img.onerror = () => img.remove();
        icon.append(img);
      });
    }
    const info = document.createElement("div"); info.className = "app-info";
    const name = document.createElement("div"); name.className = "app-name"; name.textContent = item.name;
    info.append(name);
    if (item.missing) {
      const repair = document.createElement("button"); repair.type = "button"; repair.className = "repair";
      repair.textContent = "Choose app…"; repair.setAttribute("aria-label", `Choose app for ${item.name}`);
      repair.onclick = () => repairApp(item);
      const missing = document.createElement("span"); missing.className = "missing"; missing.textContent = "App not found · ";
      missing.append(repair); info.append(missing);
    }
    const keys = document.createElement("div"); keys.className = "keys"; keys.setAttribute("aria-label", `Space and ${item.key}`);
    const space = document.createElement("kbd"); space.className = "space-key"; space.textContent = "space";
    const plus = document.createElement("span"); plus.className = "key-plus"; plus.textContent = "+";
    const key = document.createElement("kbd"); key.textContent = item.key; keys.append(space, plus, key);
    const actions = document.createElement("div"); actions.className = "row-actions";
    const edit = document.createElement("button"); edit.type = "button"; edit.textContent = "Edit"; edit.setAttribute("aria-label", `Edit ${item.name} shortcut`); edit.onclick = () => openEditor(item);
    const remove = document.createElement("button"); remove.type = "button"; remove.textContent = "Delete"; remove.setAttribute("aria-label", `Delete ${item.name} shortcut`); remove.onclick = () => confirmRemoval(item);
    actions.append(edit, remove); row.append(icon, info, keys, actions); list.append(row);
  }
}
function render(next) {
  state = next;
  if (!timingDirty) setTimingValues(state.timing);
  setTimingDisabled(false);
  $("hold-summary").textContent = state.timing.holdMs;
  $("toggle").disabled = state.activation === "waiting";
  $("toggle").setAttribute("aria-checked", String(state.enabled));
  const activation = state.activation;
  const blocker = $("blocker"), action = $("blocker-action"), cancel = $("blocker-cancel");
  blocker.hidden = !["waiting", "needsAccess", "conflict", "failed"].includes(activation);
  action.hidden = true; cancel.hidden = true; action.onclick = null;
  if (activation === "waiting" || activation === "needsAccess") {
    $("blocker-text").textContent = activation === "waiting" ? "Waiting for keyboard shortcut permission." : "Puck needs permission to use global shortcuts.";
    action.hidden = false; action.textContent = "Open System Settings"; action.onclick = () => run("OpenPermissionSettings");
    cancel.hidden = false;
  } else if (activation === "conflict") {
    $("blocker-text").textContent = "Quit SpaceLauncher to let Puck handle Space shortcuts.";
    action.hidden = false; action.textContent = "Check again"; action.onclick = requestResume;
    cancel.hidden = false;
  } else if (activation === "failed") {
    $("blocker-text").textContent = state.activationMessage || "Could not enable shortcuts.";
    cancel.hidden = false;
  }
  renderMappings(state.mappings);
}
function renderLoginItem(login) {
  loginState = login;
  const toggle = $("login-toggle");
  const requested = login.status === "enabled" || login.status === "requiresApproval";
  toggle.setAttribute("aria-checked", String(requested));
  toggle.disabled = loginBusy;
  toggle.setAttribute("aria-busy", String(loginBusy));
  let text = "", canOpen = false;
  if (login.status === "requiresApproval") {
    text = login.message ? `Waiting for approval in Login Items. ${login.message}` : "Waiting for approval in Login Items.";
    canOpen = login.canOpenSettings === true;
  } else if (login.status === "notFound") {
    text = login.message || "macOS can't find Puck's login item. Run the signed Puck app, then try again.";
  } else if (login.status === "error") {
    text = login.message || "Could not read the login item status.";
  } else if (login.message) {
    text = login.message;
  }
  $("login-status").textContent = text;
  $("login-settings").hidden = !canOpen;
}
async function refreshLoginItem() {
  if (loginBusy) return;
  try { renderLoginItem(await call("LoginItemStatus")); }
  catch (error) {
    renderLoginItem({status: "error", message: `Could not read the login item status: ${error.message || String(error)}`});
  }
}
function enqueue(task) {
  const result = queue.then(task);
  queue = result.catch(() => {});
  return result;
}
async function update(method, ...args) {
  message("");
  try { render(await call(method, ...args)); return true; }
  catch (error) {
    try { render(await call("State")); } catch (_) {}
    if (state?.activation !== "failed" || !["Enable", "ResumeEnable", "OpenPermissionSettings"].includes(method)) {
      message(error.message || String(error));
    }
    return false;
  }
}
const run = (method, ...args) => enqueue(() => update(method, ...args));
function requestResume() {
  if (resumePending) return;
  resumePending = true;
  enqueue(async () => {
    resumePending = false;
    await update("ResumeEnable");
  });
}
function openEditor(item) {
  editing = item ? item.key : ""; selectedPath = item && !item.missing ? item.path : "";
  $("editor-title").textContent = item ? "Edit shortcut" : "New shortcut";
  $("delete").hidden = !item;
  $("key").value = item ? item.key : ""; $("chosen").textContent = selectedPath || "No app selected";
  $("editor").hidden = false; message(""); $("key").focus();
}
function repairApp(item) {
  return enqueue(async () => {
    try {
      const path = await call("Pick");
      if (path) await update("Save", item.key, {key: item.key, path, name: ""});
    } catch (error) { message(error.message || String(error)); }
  });
}
function pickApp() {
  return enqueue(async () => {
    try { const path = await call("Pick"); if (path) { selectedPath = path; $("chosen").textContent = path; } }
    catch (error) { message(error.message || String(error)); }
  });
}
$("key").addEventListener("keydown", e => {
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  const match = /^(?:Key([A-Z])|Digit([0-9]))$/.exec(e.code);
  if (match) { e.preventDefault(); e.target.value = match[1] || match[2]; }
  else if (e.key.length === 1) e.preventDefault();
});
$("key").addEventListener("input", e => { e.target.value = e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 1); });
$("add").onclick = () => openEditor(null);
$("cancel").onclick = () => { $("editor").hidden = true; $("add").focus(); message(""); };
function confirmRemoval(item) {
  const dialog = $("remove-dialog");
  if (!item || dialog.open) return;
  $("remove-title").textContent = `Delete Space + ${item.key}?`;
  $("remove-detail").textContent = `This removes the shortcut to ${item.name} from Puck. It does not delete the app.`;
  dialog.returnValue = "";
  dialog.addEventListener("close", async () => {
    if (dialog.returnValue !== "delete") return;
    if (await run("Delete", item.key)) {
      if (editing === item.key) { editing = ""; $("editor").hidden = true; }
      $("add").focus();
      message(`Deleted Space + ${item.key}.`);
    }
  }, {once: true});
  dialog.showModal();
}
$("delete").onclick = () => confirmRemoval(state?.mappings.find(item => item.key === editing));
$("keep-shortcut").onclick = () => $("remove-dialog").close("cancel");
$("remove-shortcut").onclick = () => $("remove-dialog").close("delete");
$("pick").onclick = pickApp;
$("editor").onsubmit = async e => {
  e.preventDefault();
  if (!selectedPath) { message("Choose an application first."); $("pick").focus(); return; }
  if (await run("Save", editing, {key: $("key").value, path: selectedPath, name: ""})) { $("editor").hidden = true; $("add").focus(); }
};
$("toggle").onclick = () => { if (state) run("Enable", !state.enabled); };
$("blocker-cancel").onclick = () => run("Enable", false);
$("login-toggle").onclick = async () => {
  if (loginBusy) return;
  const requested = loginState !== null && (loginState.status === "enabled" || loginState.status === "requiresApproval");
  loginBusy = true;
  $("login-toggle").disabled = true;
  $("login-toggle").setAttribute("aria-busy", "true");
  try {
    renderLoginItem(await call("SetLaunchAtLogin", !requested));
  } catch (error) {
    renderLoginItem({status: "error", message: `Could not update launch at login: ${error.message || String(error)}`});
  } finally {
    loginBusy = false;
    $("login-toggle").disabled = false;
    $("login-toggle").setAttribute("aria-busy", "false");
  }
};
$("login-settings").onclick = async () => {
  try { await call("OpenLoginItemsSettings"); }
  catch (error) {
    $("login-status").textContent = `Could not open Login Items settings: ${error.message || String(error)}`;
  }
};
for (const id of ["hold-ms", "guard-ms"]) {
  $(id).addEventListener("input", () => {
    timingDirty = true;
    $(id).removeAttribute("aria-invalid");
    timingMessage("");
  });
}
function saveTiming(timing, success) {
  setTimingDisabled(true);
  timingMessage("Saving timing…");
  enqueue(async () => {
    try {
      const result = await call("SaveTiming", timing);
      timingDirty = false;
      render(result);
      timingMessage(success);
    } catch (error) {
      timingMessage(`Could not save timing: ${error.message || String(error)}`, true);
    } finally {
      setTimingDisabled(false);
    }
  });
}
$("timing-form").onsubmit = e => {
  e.preventDefault();
  for (const id of ["hold-ms", "guard-ms"]) {
    const input = $(id);
    if (!input.validity.valid || !Number.isInteger(input.valueAsNumber)) {
      input.setAttribute("aria-invalid", "true");
      timingMessage("Enter a whole number from 0 to 2000 milliseconds for each setting.", true);
      input.focus();
      return;
    }
    input.removeAttribute("aria-invalid");
  }
  saveTiming({holdMs: $("hold-ms").valueAsNumber, guardMs: $("guard-ms").valueAsNumber}, "Timing saved.");
};
$("timing-defaults").onclick = () => {
  setTimingValues(state.recommendedTiming);
  timingDirty = true;
  for (const id of ["hold-ms", "guard-ms"]) $(id).removeAttribute("aria-invalid");
  saveTiming(state.recommendedTiming, "Default timing restored.");
};
window.addEventListener("focus", () => { requestResume(); refreshLoginItem(); });
window.mygo.on("puck:focus", () => { requestResume(); refreshLoginItem(); });
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible") { requestResume(); refreshLoginItem(); }
});
run("State");
refreshLoginItem();
