const reports = new Map();
let host;
let lastCommand;
let publishing = false;

function connect() {
    if (host) return host;
    const port = chrome.runtime.connectNative("io.github.aminiameva.contextbar.media");
    host = port;
    port.onDisconnect.addListener(() => {
        void chrome.runtime.lastError;
        if (host === port) host = undefined;
    });
    port.onMessage.addListener(reply => {
        const command = reply.command;
        if (!command || command.id === lastCommand
            || (typeof command.paused !== "boolean" && !Number.isFinite(command.fraction))) return;
        const target = [...reports.values()].find(item => item.report.token === command.token
            && Date.now() - item.updated < 2500);
        if (!target) return;
        lastCommand = command.id;
        chrome.tabs.sendMessage(target.tabID, command, {frameId: target.frameID}).catch(() => {});
    });
    return port;
}

async function publish() {
    if (publishing) return;
    publishing = true;
    try {
        const now = Date.now();
        for (const [key, item] of reports) {
            if (now - item.updated >= 2500) reports.delete(key);
        }
        if (!reports.size) {
            if (host) host.disconnect();
            host = undefined;
            return;
        }
        const [active] = await chrome.tabs.query({active: true, lastFocusedWindow: true});
        const candidates = [...reports.values()];
        const selected = candidates.find(item => item.tabID === active?.id && !item.report.paused)
            ?? candidates.find(item => item.tabID === active?.id)
            ?? candidates.find(item => !item.report.paused);
        if (selected) connect().postMessage(selected.report);
    } catch {
        // Native host registration is optional. Playback in the browser continues independently.
    } finally {
        publishing = false;
    }
}

chrome.runtime.onMessage.addListener((message, sender) => {
    if (!sender.tab?.id || !Number.isInteger(sender.frameId) || !/^https?:\/\//.test(sender.url ?? "")
        || typeof message?.token !== "string" || !/^[0-9a-f-]{36}$/.test(message.token)
        || !Number.isFinite(message.position) || !Number.isFinite(message.duration)
        || message.duration <= 0 || message.position < 0 || message.position > message.duration
        || typeof message.paused !== "boolean") return;

    const {token, position, duration, paused, supportsTransport} = message;
    reports.set(`${sender.tab.id}:${sender.frameId}`, {
        tabID: sender.tab.id, frameID: sender.frameId, updated: Date.now(),
        report: {token, position, duration, paused, supportsTransport: supportsTransport === true}
    });
    void publish();
});

chrome.tabs.onRemoved.addListener(tabID => {
    for (const [key, item] of reports) {
        if (item.tabID === tabID) reports.delete(key);
    }
});
chrome.tabs.onActivated.addListener(() => { void publish(); });
