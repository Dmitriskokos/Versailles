// What the pill, the answer and the open microphone are made of: the surface with its two shadows, and words that fade out where it ends.
import Clutter from 'gi://Clutter';
import Cogl from 'gi://Cogl';
import GObject from 'gi://GObject';
import Shell from 'gi://Shell';
import St from 'gi://St';
import {css, surface} from './look.js';

/** How far the shadows go. */
const SPREAD = 64;

/** While the surface is narrower than its words, they fade out before its edge instead of being cut by it. */
const Reach = GObject.registerClass(class VersaillesReach extends Shell.GLSLEffect {
    vfunc_build_pipeline() {
        this.add_glsl_snippet(Cogl.SnippetHook.FRAGMENT, 'uniform float whole; uniform float edge; uniform float missing;',
            'cogl_color_out *= 1.0 - missing * clamp((cogl_tex_coord_in[0].x * whole - edge + 44.0) / 34.0, 0.0, 1.0);', false);
    }

    set(whole, edge, kept) {
        this._names ??= ['whole', 'edge', 'missing'].map(name => this.get_uniform_location(name));
        [whole, edge - kept, Math.min(1, Math.max(0, (whole - edge) / 24))].forEach((value, i) => this.set_uniform_float(this._names[i], 1, [value]));
        this.queue_repaint();
    }
});

/** Shows as much of `actor` as fits in `edge`, when it was laid out for `whole`. `kept`: at the end of it, of what is over the words. */
export function reach(actor, whole, edge, height, kept = 0) {
    const isCut = edge < whole - 0.5;
    let effect = actor.get_effect('reach');
    if (!effect) {
        actor.add_effect_with_name('reach', effect = new Reach({enabled: false}));
        // The effect is as wide as the whole of it, and not as what is cut.
        actor.clip_to_allocation = true;
    }
    actor.set_clip(0, 0, edge, height);
    effect.enabled = isCut;
    if (isCut) effect.set(whole, edge, kept);
}

export class Glass {
    /** Under everything of `actor`. `most`: how wide and how high it gets. `shadows`: how far each one spreads and falls, when not as the pill's. */
    constructor(actor, most, radius, shadows = null) {
        [this._widest, this._highest] = most;
        this._radius = radius;
        this._distances = shadows;
        this._falls = [0, 0];
        this._body = new St.DrawingArea();
        this._body.connect('repaint', () => {
            const context = this._body.get_context();
            if (this._colours) surface(context, this._body.width, this._body.height, this._colours, radius);
            context.$dispose();
        });
        // The shell blurs a shadow again for each new size, which takes longer than a frame. This one always is of the largest surface, and
        // what is seen are its four corners, each in its place.
        this._shadows = [0, 1].map(() => new St.Widget({width: this._widest, height: this._highest}));
        this._corners = this._shadows.map(shadow => [0, 1, 2, 3].map(i => {
            const corner = new Clutter.Actor();
            corner.add_child(i ? new Clutter.Clone({source: shadow}) : shadow);
            actor.add_child(corner);
            return corner;
        }));
        actor.add_child(this._body);
    }

    paint(colours) {
        this._colours = colours;
        this._shadows.forEach((shadow, i) => {
            const [blur, down, colour] = colours.shadows[i], [wide, low] = this._distances?.[i] ?? [blur, down];
            this._falls[i] = low;
            shadow.style = `border-radius: ${this._radius}px; box-shadow: 0 ${low}px ${wide}px ${css(colour)};`;
        });
        this._body.queue_repaint();
        if (this._body.width) this._placeShadows(this._body.width, this._body.height);
    }

    setSize(width, height) {
        if (this._body.width === width && this._body.height === height) return;
        this._body.set_size(width, height);
        this._body.queue_repaint();
        this._placeShadows(width, height);
    }

    _placeShadows(width, height) {
        const right = width - this._widest, bottom = height - this._highest;
        this._corners.forEach((corners, i) => corners.forEach((corner, at) => {
            // They meet in the middle of the shadow, which is lower than the middle of what throws it.
            const isRight = at % 2, isLow = at > 1, middle = height / 2 + this._falls[i];
            corner.set_position(isRight ? right : 0, isLow ? bottom : 0);
            corner.set_clip(isRight ? this._widest - width / 2 : -SPREAD, isLow ? middle - bottom : -SPREAD,
                SPREAD + width / 2, SPREAD + (isLow ? height - middle : middle));
        }));
    }
}
