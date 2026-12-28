"use strict";
const { Plugin } = require("@opencode/plugin/gui");

function decodeServer(value) {
  try {
    const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
    const padded = normalized + "=".repeat((4 - (normalized.length % 4)) % 4);
    const decoded = atob(padded);
    return /^[\x20-\x7e]+$/.test(decoded) ? decoded : value;
  } catch {
    return value;
  }
}

function parseDeepLink(raw) {
  if (typeof raw !== "string") return undefined;
  let url;
  try {
    url = new URL(raw);
  } catch {
    return undefined;
  }
  if (url.protocol !== "opencode:") return undefined;

  const parts = url.pathname.split("/").filter(Boolean);
  let server;
  let session;
  if (url.host === "server") {
    server = parts[0];
    session = parts[2];
    if (parts[1] !== "session") return undefined;
  } else if (parts[0] === "server") {
    server = parts[1];
    session = parts[3];
    if (parts[2] !== "session") return undefined;
  } else if (url.host === "session") {
    server = parts[0];
    session = parts[1];
  }
  if (!server || !session) return undefined;
  return { server: decodeServer(server), session };
}

Object.defineProperties(exports, {
  __esModule: { value: true },
  [Symbol.toStringTag]: { value: "Module" },
});

exports.default = Plugin.define({
  setup(ctx) {
    function consume(urls) {
      if (!urls || urls.length === 0) return;
      const unique = new Set();
      for (const raw of urls) {
        if (typeof raw !== "string" || unique.has(raw)) continue;
        unique.add(raw);
        const target = parseDeepLink(raw);
        if (!target) continue;
        try {
          ctx.tabs.open({ server: target.server, id: target.session }, { focus: true });
        } catch (error) {
          console.warn("[opencode-notify] cannot open session", error);
        }
      }
    }

    function onDeepLink(event) {
      consume(event && event.detail ? event.detail.urls : []);
      if (window.__OPENCODE__) window.__OPENCODE__.deepLinks = [];
    }

    window.addEventListener("opencode:deep-link", onDeepLink);
    consume(window.__OPENCODE__ ? window.__OPENCODE__.deepLinks : []);
    if (window.__OPENCODE__) window.__OPENCODE__.deepLinks = [];

    return () => window.removeEventListener("opencode:deep-link", onDeepLink);
  },
});
