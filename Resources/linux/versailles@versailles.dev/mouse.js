// Which movements of the mouse are the person taking over, by the rule of Windows (`hooks.cpp`): not a tremor, not an event that
// goes nowhere, and not what the program moved.

// In the points of the desktop, which grow with the scale of the screen.
const FAR = 6;
// After this long still, how far it went counts from where it rested.
const RESTED_MS = 500;
const AGAIN_MS = 40;

export class Movement {
    constructor(x, y) { this.put(x, y); }

    /** Where the pointer is, by the hand of the program or by a click: the person's movement counts from here. */
    put(x, y) {
        this._from = this._last = [x, y];
        this._seen = this._told = null;
    }

    /** True when what was seen at `now`, in milliseconds, is a movement of the person to tell of. */
    moved(x, y, now) {
        if (x === this._last[0] && y === this._last[1]) return false;
        if (this._seen !== null && now - this._seen >= RESTED_MS) this._from = this._last;
        this._last = [x, y];
        this._seen = now;
        if (Math.hypot(x - this._from[0], y - this._from[1]) < FAR) return false;
        if (this._told !== null && now - this._told < AGAIN_MS) return false;
        this._from = this._last;
        this._told = now;
        return true;
    }
}
