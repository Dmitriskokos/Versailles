// What Enter in the bar, and a press on Confirm, count of the question on the pill. Pure, so that it is tried without a desktop.

/**
 * How long the question had been on the screen as the key went down, in ms; negative when it was not there yet.
 *
 * @param {?number} drawn when its first frame was painted, on the monotonic clock; null before that
 * @param {number} pressed the time of the key's own event, on the same clock cut to 32 bits
 * @param {number} now when the key is heard, which may be long after
 */
export const drawnFor = (drawn, pressed, now) => drawn === null ? -1 : Math.min(Math.floor(now - drawn), (pressed - Math.floor(drawn)) | 0);
