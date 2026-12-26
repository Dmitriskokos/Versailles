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

    set(whole, edge) {
        this._names ??= ['whole', 'edge', 'missing'].map(name => this.get_uniform_location(name));
        [whole, edge, Math.min(1, Math.max(0, (whole - edge) / 24))].forEach((value, i) => this.set_uniform_float(this._names[i], 1, [value]));
        this.queue_repaint();
    }
});

/** Shows as much of `actor` as fits in `edge`, when it was laid out for `whole`. */
export function reach(actor, whole, edge, height) {
    const isCut = edge < whole - 0.5;
    let effect = actor.get_effect('reach');
    if (!effect) {
        actor.add_effect_with_name('reach', effect = new Reach({enabled: false}));
        // The effect is as wide as the whole of it, and not as what is cut.
        actor.clip_to_allocation = true;
    }
    actor.set_clip(0, 0, edge, height);
    effect.enabled = isCut;
    if (isCut) effect.set(whole, edge);
}

export class Glass {
    /** Under everything of `actor`. `widest`: the most it gets. `shadows`: how far each one spreads and falls, when it is not as the pill's. */
    constructor(actor, widest, radius, shadows = null) {
        this._widest = widest;
        this._radius = radius;
        this._distances = shadows;
        this._body = new St.DrawingArea();
        this._body.connect('repaint', () => {
            const context = this._body.get_context();
            if (this._colours) surface(context, this._body.width, this._body.height, this._colours, radius);
            context.$dispose();
        });
        // The shell blurs a shadow again for each new size, which takes longer than a frame. This one is always as wide as the widest
        // surface, and what is seen is one end of it on each side of the middle.
        this._shadows = [0, 1].map(() => new St.Widget({width: widest}));
        this._halves = [new Clutter.Actor(), new Clutter.Actor()];
        for (const shadow of this._shadows) {
            this._halves[0].add_child(shadow);
            this._halves[1].add_child(new Clutter.Clone({source: shadow}));
        }
        for (const part of [...this._halves, this._body]) actor.add_child(part);
    }

    paint(colours) {
        this._colours = colours;
        this._shadows.forEach((shadow, i) => {
            const [blur, down, colour] = colours.shadows[i], [wide, low] = this._distances?.[i] ?? [blur, down];
            shadow.style = `border-radius: ${this._radius}px; box-shadow: 0 ${low}px ${wide}px ${css(colour)};`;
        });
        this._body.queue_repaint();
    }

    setSize(width, height) {
        if (this._body.width !== width || this._body.height !== height) {
            this._body.set_size(width, height);
            this._body.queue_repaint();
        }
        for (const shadow of this._shadows) shadow.height = height;
        const [left, right] = this._halves;
        right.x = width - this._widest;
        left.set_clip(-SPREAD, -SPREAD, SPREAD + width / 2, height + 2 * SPREAD);
        right.set_clip(this._widest - width / 2, -SPREAD, SPREAD + width / 2, height + 2 * SPREAD);
    }
}
