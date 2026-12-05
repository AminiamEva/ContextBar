const identifiers = new WeakMap();
let reportedMedia;

function selectable(media) {
    return Number.isFinite(media.duration) && media.duration > 0
        && media.readyState >= 1 && media.seekable.length > 0 && !media.ended && (!media.paused || media.currentTime > 0);
}

function report() {
    const media = [...document.querySelectorAll("video, audio")].filter(selectable);
    reportedMedia = media.find(item => !item.paused) ?? media[0];
    if (!reportedMedia) return;

    if (!identifiers.has(reportedMedia)) identifiers.set(reportedMedia, crypto.randomUUID());
    chrome.runtime.sendMessage({
        token: identifiers.get(reportedMedia),
        position: reportedMedia.currentTime,
        duration: reportedMedia.duration,
        paused: reportedMedia.paused
    }).catch(() => {});
}

chrome.runtime.onMessage.addListener(command => {
    if (!reportedMedia || identifiers.get(reportedMedia) !== command?.token || !selectable(reportedMedia)
        || !Number.isFinite(command.fraction) || command.fraction < 0 || command.fraction > 1) return;
    try {
        reportedMedia.currentTime = reportedMedia.duration * command.fraction;
        report();
    } catch {
        // The media element can be replaced or stop being seekable between the report and the command.
    }
});

setInterval(report, 750);
document.addEventListener("play", report, true);
document.addEventListener("seeked", report, true);
