"use strict";

const terminalDialog = document.querySelector("#terminal-dialog");
const terminalLogin = document.querySelector("#terminal-login");
const terminalScreen = document.querySelector("#terminal-screen");
const terminalStatus = document.querySelector("#terminal-status");
const terminalServer = document.querySelector("#terminal-server");
const terminalStart = terminalLogin.querySelector("button");
const encoder = new TextEncoder();
const pause = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
let terminal;
let fitAddon;
let selectedScript;
let active;
let token = "";

function openInstaller(script, revision) {
  selectedScript = {path: script.path, revision};
  terminalServer.replaceChildren(...savedServers.map((host) => new Option(host.name, host.id)));
  if (selectedHost) terminalServer.value = selectedHost;
  document.querySelector("#terminal-title").textContent = "SSH-Installation · " + (active?.path || script.name);
  terminalLogin.hidden = Boolean(active);
  terminalScreen.hidden = !active;
  if (!active) terminalStatus.textContent = "";
  terminalDialog.showModal();
  if (active) fitTerminal();
}

async function authenticatedRequest(path, body) {
  const headers = {Authorization: "Bearer " + token};
  const options = {headers};
  if (body) {
    options.method = "POST";
    headers["Content-Type"] = "application/json";
    options.body = JSON.stringify(body);
  }
  const response = await fetch("/api/" + path, options);
  const result = await response.json();
  if (!response.ok && !result.id) {
    const error = new Error(result.error || "SSH-Verbindung unterbrochen.");
    error.status = response.status;
    throw error;
  }
  return result;
}

function terminalRequest(path, body) {
  return authenticatedRequest("ssh/" + path, body);
}
function terminalSize() {
  return {columns: Math.max(12, Math.min(terminal.cols, 350)), rows: Math.max(5, Math.min(terminal.rows, 150))};
}

function fitTerminal() {
  if (!active || !terminalDialog.open) return;
  fitAddon.fit();
  terminalRequest("resize", {id: active.id, ...terminalSize()}).catch(() => {});
}

async function readTerminal(session) {
  let offset = 0;
  while (active === session) {
    try {
      const chunk = await terminalRequest("session?id=" + session.id + "&offset=" + offset);
      if (chunk.truncated) terminal.writeln("\r\n[Ältere Ausgabe konnte nicht wiederhergestellt werden.]\r\n");
      if (chunk.data) terminal.write(Uint8Array.from(atob(chunk.data), (character) => character.charCodeAt(0)));
      offset = chunk.offset;
      if (chunk.exit !== null) {
        terminalStatus.textContent = chunk.exit === 0 ? "Installer beendet." : "Installer beendet · Rückgabecode " + chunk.exit;
        active = null;
        terminalLogin.hidden = false;
        return;
      }
      await pause(120);
    } catch (error) {
      terminalStatus.textContent = error.message;
      if (error.status === 401 || error.status === 404) {
        active = null;
        terminalLogin.hidden = false;
        return;
      }
      await pause(1800);
    }
  }
}

function queueInput(text) {
  const session = active;
  if (!session) return;
  session.pending += text;
  if (!session.sending) void sendInputs(session);
}

async function sendInputs(session) {
  session.sending = true;
  try {
    await pause(25);
    while (active === session && session.pending) {
      const data = encoder.encode(session.pending);
      session.pending = "";
      let sent = 0;
      while (active === session && sent < data.length) {
        const part = data.subarray(sent, sent + 1024);
        const result = await terminalRequest("input", {id: session.id, data: btoa(String.fromCharCode(...part))});
        sent += result.written;
        if (!result.written) await pause(150);
      }
    }
  } catch (error) {
    terminalStatus.textContent = error.message;
    session.pending = "";
  } finally {
    session.sending = false;
  }
}

terminalLogin.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (active) return;
  terminalStart.disabled = true;
  terminalStatus.textContent = "SSH-Verbindung wird gestartet …";
  try {
    terminalScreen.hidden = false;
    if (!terminal) {
      terminal = new Terminal({
        cursorBlink: true,
        fontSize: 13,
        scrollback: 1500,
        theme: {background: "#0d1114", foreground: "#f0f4ec", cursor: "#dcf58c"},
        linkHandler: {activate: () => {}, allowNonHttpProtocols: false},
      });
      fitAddon = new FitAddon.FitAddon();
      terminal.loadAddon(fitAddon);
      terminal.open(terminalScreen);
      terminal.onData(queueInput);
      new ResizeObserver(fitTerminal).observe(terminalScreen);
    }
    fitAddon.fit();
    const result = await terminalRequest("session", {...selectedScript, server: terminalServer.value, ...terminalSize()});
    terminal.reset();
    active = {id: result.id, path: result.path, pending: "", sending: false};
    document.querySelector("#terminal-title").textContent = "SSH-Installation · " + result.path;
    terminalLogin.hidden = true;
    terminalStatus.textContent = result.host ? "SSH · " + result.host : "Laufendes Terminal wieder geöffnet.";
    terminal.focus();
    void readTerminal(active);
  } catch (error) {
    terminalScreen.hidden = true;
    terminalStatus.textContent = error.message;
  } finally {
    terminalStart.disabled = false;
  }
});
