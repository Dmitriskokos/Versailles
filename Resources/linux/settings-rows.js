// Rows that touch each other, and that change places when they are dragged by the handle: `ProviderReorderCoordinator` on the Mac.
import Adw from 'gi://Adw?version=1';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Graphene from 'gi://Graphene';
import Gsk from 'gi://Gsk?version=4.0';
import Gtk from 'gi://Gtk?version=4.0';

/** One under the other, each away from its place as much as `away` says. */
const Places = GObject.registerClass(class VersaillesPlaces extends Gtk.LayoutManager {
    vfunc_get_request_mode() { return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH; }

    vfunc_measure(rows, orientation, forSize) {
        let least = 0, natural = 0;
        for (const row of rows.all) {
            const [min, nat] = row.measure(orientation, forSize);
            if (orientation === Gtk.Orientation.VERTICAL) {
                least += min;
                natural += nat;
            } else {
                least = Math.max(least, min);
                natural = Math.max(natural, nat);
            }
        }
        return [least, natural, -1, -1];
    }

    vfunc_allocate(rows, width) {
        let y = 0;
        for (const row of rows.all) {
            const [height] = row.measure(Gtk.Orientation.VERTICAL, width);
            row.allocate(width, height, -1, new Gsk.Transform().translate(new Graphene.Point({x: 0, y: y + (rows.away.get(row) ?? 0)})));
            y += height;
        }
    }
});

/** How many places a row moved, for those as high as `heights`, when it is `by` away from its own: one for each whose middle its edge passed. */
export function placesMoved(heights, from, by) {
    let to = 0, y = 0;
    const top = heights.slice(0, from).reduce((sum, height) => sum + height, 0) + by, bottom = top + heights[from];
    heights.forEach((height, i) => {
        if (i !== from && y + height / 2 < (i < from ? top : bottom)) to++;
        y += height;
    });
    return to - from;
}

function handleOf(widget) {
    if (widget.versaillesMove) return widget;
    for (let child = widget.get_first_child(); child; child = child.get_next_sibling()) {
        const handle = handleOf(child);
        if (handle) return handle;
    }
    return null;
}

export const Rows = GObject.registerClass(class VersaillesRows extends Gtk.Box {
    start() {
        this.away = new Map();
        this.lifted = null;
        this.layout_manager = new Places();
        // On what does not move, or the row would run away from the hand that takes it.
        const drag = new Gtk.GestureDrag();
        drag.connect('drag-begin', (_drag, x, y) => {
            const row = this.all.find(one => handleOf(one)?.compute_bounds(this)[1].contains_point(new Graphene.Point({x, y})));
            if (!row) {
                drag.set_state(Gtk.EventSequenceState.DENIED);
                return;
            }
            drag.set_state(Gtk.EventSequenceState.CLAIMED);
            this.motion?.skip();
            this.forget();
            this.lifted = row;
            const handle = this.handle = handleOf(row);
            this.moved = 0;
            row.add_css_class('lifted');
            handle.set_cursor_from_name('grabbing');
        });
        drag.connect('drag-update', (_drag, _x, y) => { if (this.lifted) this.follow(y); });
        drag.connect('drag-end', () => { if (this.lifted) this.drop(); });
        drag.connect('cancel', () => {
            this.moved = 0;
            if (this.lifted) this.drop();
        });
        this.add_controller(drag);
        this.connect('unmap', () => {
            this.motion?.skip();
            this.forget();
        });
        return this;
    }

    get all() {
        const all = [];
        for (let row = this.get_first_child(); row; row = row.get_next_sibling()) all.push(row);
        return all;
    }

    /** The one in the hand is over the others. */
    vfunc_snapshot(snapshot) {
        for (const row of this.all) if (row !== this.lifted) this.snapshot_child(row, snapshot);
        if (this.lifted) this.snapshot_child(this.lifted, snapshot);
    }

    follow(y) {
        const {all, lifted} = this, at = all.indexOf(lifted), heights = all.map(row => row.get_height());
        const above = heights.slice(0, at).reduce((sum, height) => sum + height, 0), whole = heights.reduce((sum, height) => sum + height, 0);
        // It stays inside its list.
        const by = Math.min(whole - above - heights[at], Math.max(-above, y));
        this.away.set(lifted, by);
        const moved = placesMoved(heights, at, by);
        if (moved !== this.moved) {
            this.moved = moved;
            this.settle(this.wanted(all, at, heights, moved), lifted);
        }
        this.queue_allocate();
    }

    /** Where the others go when the one at `at` has moved so many places. */
    wanted(all, at, heights, moved) {
        const wanted = new Map();
        all.forEach((row, i) => wanted.set(row, i > at && i <= at + moved ? -heights[at] : i < at && i >= at + moved ? heights[at] : 0));
        const passed = moved > 0 ? heights.slice(at + 1, at + moved + 1) : heights.slice(at + moved, at);
        wanted.set(all[at], Math.sign(moved) * passed.reduce((sum, height) => sum + height, 0));
        return wanted;
    }

    settle(wanted, except = null, done = () => {}) {
        this.motion?.pause();
        const from = new Map(this.away);
        this.motion = new Adw.TimedAnimation({widget: this, value_from: 0, value_to: 1, duration: 220, easing: Adw.Easing.EASE_OUT_CUBIC,
            target: Adw.CallbackAnimationTarget.new(part => {
                for (const [row, to] of wanted) if (row !== except) this.away.set(row, (from.get(row) ?? 0) + (to - (from.get(row) ?? 0)) * part);
                this.queue_allocate();
            })});
        this.motion.connect('done', done);
        this.motion.play();
    }

    drop() {
        const {all, lifted, handle, moved} = this, at = all.indexOf(lifted), heights = all.map(row => row.get_height());
        handle.set_cursor_from_name('grab');
        this.settle(this.wanted(all, at, heights, moved), null, () => {
            lifted.remove_css_class('lifted');
            if (this.lifted === lifted) this.lifted = null;
        });
        if (!moved) return;
        handle.versaillesMove(moved);
        // The program says the page again in the new order. When it does not, the row was not moved.
        this.waiting = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 1500, () => {
            this.waiting = 0;
            if (this.get_mapped()) this.settle(new Map(all.map(row => [row, 0])));
            return GLib.SOURCE_REMOVE;
        });
    }

    forget() {
        if (this.waiting) GLib.source_remove(this.waiting);
        this.waiting = 0;
        this.lifted?.remove_css_class('lifted');
        this.lifted = null;
        this.away.clear();
    }
});
