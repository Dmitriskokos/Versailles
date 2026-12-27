// The physical movement of one drawn key, in monotonic seconds. No toolkit lives here, so the frames can be tested on their own.

/** The cubic Bézier (0.23, 1), (0.32, 1), solved for x as SwiftUI's timing curve does. */
export function pressCurve(part) {
    const x = Math.max(0, Math.min(1, part));
    let low = 0, high = 1;
    for (let i = 0; i < 16; i++) {
        const t = (low + high) / 2;
        const at = 3 * (1 - t) ** 2 * t * .23 + 3 * (1 - t) * t ** 2 * .32 + t ** 3;
        if (at < x) low = t; else high = t;
    }
    const t = (low + high) / 2;
    return 3 * (1 - t) ** 2 * t + 3 * (1 - t) * t ** 2 + t ** 3;
}

/** Where a key is `elapsed` seconds after its target changed. `from` and `velocity` belong to the face already on screen. */
export function keyPressAt(key, elapsed) {
    const time = Math.max(0, elapsed);
    if (key.target) return key.from + (1 - key.from) * pressCurve(time / .09);
    // SwiftUI's spring(response: 0.25, dampingRatio: 0.72), around the resting face at zero.
    const frequency = 2 * Math.PI / .25, damping = .72 * frequency;
    const root = Math.sqrt(frequency ** 2 - damping ** 2);
    const value = key.from, velocity = key.velocity || 0;
    const a = value, b = (velocity + damping * value) / root;
    return Math.exp(-damping * time) * (a * Math.cos(root * time) + b * Math.sin(root * time));
}

/** The visible position and its velocity, for handing an interrupted movement to the next one. */
export function advanceKey(key, now) {
    const elapsed = Math.max(0, now - key.started);
    if (elapsed === 0) return {progress: key.from, velocity: key.velocity || 0};
    const progress = keyPressAt(key, elapsed);
    if (key.target && elapsed >= .09) return {progress: 1, velocity: 0};
    const step = Math.min(.001, elapsed);
    const before = keyPressAt(key, Math.max(0, elapsed - step));
    return {progress, velocity: step ? (progress - before) / step : (key.velocity || 0)};
}

/** Where a key lands `elapsed` seconds after it appears: SwiftUI's spring(response: 0.48, dampingRatio: 0.74) from 0 to 1, as `ShortcutKeycap` does. */
export function landingAt(elapsed) {
    if (elapsed <= 0) return 0;
    const frequency = 2 * Math.PI / .48, damping = .74, damped = frequency * Math.sqrt(1 - damping ** 2);
    return 1 - Math.exp(-damping * frequency * elapsed) * (Math.cos(damped * elapsed) + damping * frequency / damped * Math.sin(damped * elapsed));
}
