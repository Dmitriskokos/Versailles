// Putting a window on a part of its screen, worked out without a desktop: `scripts/tests/linux-place.js` tries it with a window
// of lies. The shell does the moving; here is the order of the steps, what is kept to put back and when the person takes over.
import GLib from 'gi://GLib';

/** How long a window may take to go where it is put, in milliseconds. */
export const PLACED_MS = 1000;

const later = ms => new Promise(done => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => {
    done();
    return GLib.SOURCE_REMOVE;
}));

/** Where `part` of the screen of a window is: [x, y, width, height], from 0 to 1, of what the bar of the shell leaves free there. */
export const spot = (window, [x, y, width, height]) => {
    const area = window.get_work_area_current_monitor();
    const left = area.x + Math.round(area.width * x), right = area.x + Math.round(area.width * (x + width));
    const top = area.y + Math.round(area.height * y), bottom = area.y + Math.round(area.height * (y + height));
    return [left, top, right - left, bottom - top];
};
export const isOn = (window, [left, top, width, height], scale) => {
    // A terminal keeps to whole letters, and so stays a little smaller.
    const letter = 40 * scale, frame = window.get_frame_rect();
    return Math.abs(frame.x - left) <= 2 && Math.abs(frame.y - top) <= 2
        && Math.abs(frame.width - width) <= letter && Math.abs(frame.height - height) <= letter;
};

/**
 * Puts `window` on `part` ([x, y, width, height], from 0 to 1) of its work area. What it answers says why it did not go:
 * `true` there; `"refused"` when the window will not move or be resized; `"timeout"` when the time ran out first; `"taken"`
 * when the person took the window in the hand meanwhile, and nothing more is done to it. On `"refused"` and `"timeout"` the
 * window is put back as it was: full screen, maximized and the frame it had before those. `byKey` leaves a browser's full
 * screen with F11, as `FullScreen` does: taken out by the shell, Chrome leaves its notice about Esc on the screen for good.
 * `keys` presses them; `taken` says when the person grabbed the window; `now` is the clock, in milliseconds. `isLeft` is asked before
 * every move, and once it says so the answer is `"left"` and the window stays as it is by then.
 */
export async function place(window, part, {byKey = false, keys, taken = () => false, isLeft = () => false, scale = 1, now = () => GLib.get_monotonic_time() / 1000} = {}) {
    const [x, y, width, height] = Array.isArray(part) && part.length === 4 && part.every(Number.isFinite) ? part : [];
    if (!(x >= 0 && y >= 0 && width >= 0.1 && height >= 0.1 && x + width <= 1 && y + height <= 1)) throw new Error('No such place');
    if (isLeft()) return 'left';
    const full = window.is_fullscreen(), flags = window.get_maximize_flags();
    if (full) {
        if (byKey) await keys([F11]);
        else window.unmake_fullscreen();
    }
    // Maximized, no window takes another size.
    if (flags) window.unmaximize();
    // The frame to go back to is the one the window returns to out of full screen or maximized, not the one it has in them:
    // read once the shell has undone them.
    if (full || flags) {
        await later(50);
        if (taken()) return 'taken';
        if (isLeft()) return 'left';
    }
    const before = window.get_frame_rect();
    const stays = why => {
        if (flags) window.set_maximize_flags(flags);
        else window.move_resize_frame(true, before.x, before.y, before.width, before.height);
        if (full) window.make_fullscreen();
        return why;
    };
    if (!window.allows_move() || !window.allows_resize()) return stays('refused');
    const there = spot(window, part), go = () => window.move_resize_frame(true, ...there);
    go();
    const began = now();
    for (let asked = began; now() < began + PLACED_MS;) {
        await later(16);
        if (taken()) return 'taken';
        if (isLeft()) return 'left';
        if (isOn(window, there, scale)) return true;
        // One that was maximized takes its old size first, and that comes after what was asked.
        if (now() - asked >= 100) { asked = now(); go(); }
    }
    return stays('timeout');
}

/** F11, the key that takes a browser out of full screen. Kept here so that the test needs no Clutter. */
export const F11 = 0xffc8;
