const identifiers = new WeakMap();
const startedSources = new WeakMap();
let reportedMedia;

function selectable(media) {
    if (!media.paused) startedSources.set(media, media.currentSrc);
    return Number.isFinite(media.duration) && media.duration > 0
        && media.readyState >= 1 && media.seekable.length > 0 && !media.ended
        && (!media.paused || media.currentTime > 0 || startedSources.get(media) === media.currentSrc);
}

function identifier(media) {
    const source = media.currentSrc;
    const known = identifiers.get(media);
    if (known?.source === source) return known.token;
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    const hex = [...bytes].map(byte => byte.toString(16).padStart(2, "0")).join("");
    const token = [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16),
        hex.slice(16, 20), hex.slice(20)].join("-");
    identifiers.set(media, {source, token});
    return token;
}

function report() {
    const media = [...document.querySelectorAll("video, audio")].filter(selectable);
    reportedMedia = media.find(item => !item.paused) ?? media[0];
    if (!reportedMedia) return;

    chrome.runtime.sendMessage({
        token: identifier(reportedMedia),
        position: reportedMedia.currentTime,
        duration: reportedMedia.duration,
        paused: reportedMedia.paused,
        supportsTransport: true
    }).catch(() => {});
}

chrome.runtime.onMessage.addListener(command => {
    const media = reportedMedia;
    if (!media || identifier(media) !== command?.token || !selectable(media)) return;
    if (typeof command.paused === "boolean") {
        if (command.paused) {
            media.pause();
            report();
        } else {
            media.play().then(report, report);
        }
        return;
    }
    if (!Number.isFinite(command.fraction) || command.fraction < 0 || command.fraction > 1) return;
    try {
        media.currentTime = media.duration * command.fraction;
        report();
    } catch {
        // The media element can be replaced or stop being seekable between the report and the command.
    }
});

setInterval(report, 750);
document.addEventListener("play", report, true);
document.addEventListener("pause", report, true);
document.addEventListener("seeked", report, true);
