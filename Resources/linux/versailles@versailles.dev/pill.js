// The pill: a capsule that falls from the panel as a drop, opens, and changes its size from one state to the next without leaving. The
// measures are the Mac's (`DobraPill.swift`, `DobraLayout.swift` and `NotchOverlay.swift`). What it shows, and for how long, is
// decided in `ui.js`.
import Cairo from 'cairo';
import Clutter from 'gi://Clutter';
import Cogl from 'gi://Cogl';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Graphene from 'gi://Graphene';
import Pango from 'gi://Pango';
import Shell from 'gi://Shell';
import St from 'gi://St';
import {CAPSULE, Motion, barHeight, ease} from './motion.js';
import {DROP, css, drop, meter, ribbon, ring, surface, symbol} from './look.js';

/** How far under the edge the capsule stops. */
const FALL = 36;
/** The highest it gets. What does not fit in it is scrolled. */
const MOST_HIGH = 148, MOST_WIDE = 640;
const MARK = 32, METER = 77, GLOW = 18;
/** How far its shadow goes. */
const REACH = 64;
const TURN_MS = 1450, SWAY = {by: 1.5, ms: 2000 * Math.PI / 5};
const BUTTONS_COME_MS = 160;
const WORDS = {size: 15, small: 15 * 0.85, detail: 13, hint: 12};

const now = () => GLib.get_monotonic_time() / 1e6;

/** While the pill is narrower than its words, they fade out before its edge instead of being cut by it. */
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

export class Pill {
    /**
     * @param {St.Widget} layer where it is drawn
     * @param {{stop, close, retry, deny, approve}} buttons which it only places
     * @param {() => void} moved its size or its place is another
     */
    constructor(layer, buttons, moved) {
        this._moved = moved;
        this._buttons = buttons;
        this._motion = this._face = null;
        this._level = 0;
        this._middle = this._edge = this._under = 0;

        const fixed = () => new Clutter.FixedLayout();
        this._drop = new St.DrawingArea({...DROP, visible: false});
        this._drop.connect('repaint', () => this._paint(this._drop, context => {
            if (this._frame?.drop != null) drop(context, this._frame.drop, this._colours);
        }));
        this.actor = new St.Widget({style_class: 'versailles-pill', layout_manager: fixed(), visible: false, reactive: true,
            offscreen_redirect: Clutter.OffscreenRedirect.AUTOMATIC_FOR_OPACITY});
        // The shell blurs a shadow again for each new size, which takes longer than a frame. This one is always as wide as the widest
        // pill, and what is seen is one end of it on each side of the middle.
        this._shadows = [0, 1].map(() => new St.Widget({width: MOST_WIDE}));
        this._halves = [new Clutter.Actor(), new Clutter.Actor()];
        for (const shadow of this._shadows) {
            this._halves[0].add_child(shadow);
            this._halves[1].add_child(new Clutter.Clone({source: shadow}));
        }
        this._body = new St.DrawingArea();
        this._body.connect('repaint', () => this._paint(this._body, context => surface(context, this._body.width, this._body.height, this._colours)));
        this._words = new St.Widget({layout_manager: fixed(), clip_to_allocation: true});
        this._reach = new Reach({enabled: false});
        this._words.add_effect(this._reach);

        // Its shadow goes around it, and is not cut.
        this._mark = new St.DrawingArea({pivot_point: new Graphene.Point({x: 0.5, y: 0.5}), height: MARK + 2 * GLOW});
        this._mark.connect('repaint', () => this._paint(this._mark, context => this._drawMark(context)));
        this._title = new St.Label();
        this._detail = new St.Label();
        this._title.clutter_text.set({line_wrap_mode: Pango.WrapMode.WORD_CHAR});
        this._lines = new St.BoxLayout({orientation: Clutter.Orientation.VERTICAL, y_expand: true, y_align: Clutter.ActorAlign.CENTER});
        this._lines.add_child(this._title);
        this._scroll = new St.ScrollView({hscrollbar_policy: St.PolicyType.NEVER, vscrollbar_policy: St.PolicyType.AUTOMATIC, overlay_scrollbars: true, child: this._lines});
        for (const child of [this._mark, this._scroll, this._detail]) this._words.add_child(child);
        for (const child of [...this._halves, this._body, this._words, ...Object.values(buttons)]) this.actor.add_child(child);
        for (const button of Object.values(buttons)) button.hide();
        layer.add_child(this._drop);
        layer.add_child(this.actor);
        Shell.util_set_hidden_from_pick(this._drop, true);

        this._clock = new Clutter.Timeline({actor: this.actor, duration: 1000, repeat_count: -1});
        this._clock.connect('new-frame', () => this._step());
    }

    destroy() {
        this._clock.stop();
        this._cancelButtons();
        this._drop.destroy();
        this.actor.destroy();
    }

    /** On the screen, and not on its way out. */
    get isOpen() { return !!this._motion && !this._motion.closing; }

    /** Where what comes under it begins. */
    get bottom() { return this._edge + this._under + FALL + (this.isOpen ? this._motion.toHeight : 0); }

    get state() { return this._face?.state; }

    /** From when its words can be read, in seconds of the monotonic clock. */
    get readableAt() { return this._motion ? this._motion.start + this._motion.readableDelay : 0; }

    paint(colours) {
        this._colours = colours;
        this._shadows.forEach((shadow, i) => {
            const [blur, down, colour] = colours.shadows[i];
            shadow.style = `border-radius: ${CAPSULE / 2}px; box-shadow: 0 ${down}px ${blur}px ${css(colour)};`;
        });
        this._dress();
        for (const area of [this._body, this._mark, this._drop]) area.queue_repaint();
    }

    /** `middle` and `edge`: of the screen, where it hangs from. `under`: how much is already hanging there. */
    place({middle, edge, width}, under) {
        const isWider = this._available !== width;
        [this._middle, this._edge, this._under, this._available] = [middle, edge, under, width];
        if (this.isOpen && isWider) {
            // Another screen: laid out again for it, where it is.
            const {width: most, height} = this._measure();
            this._motion = Motion.to(this._motion, now(), most, {height, inPlace: true, reduced: !St.Settings.get().enable_animations});
            this._dress();
            this._go();
        } else if (this._motion) {
            this._draw();
        }
    }

    /**
     * `kind`: of what the person can do, a group of buttons. `isMessage`: `title` is all there is to read, as long as it is. `isWide`: as
     * wide as its detail.
     * @param {{state: string, title: string, detail: ?string, isMessage: boolean, isWide: ?boolean, kind: ?string}} face
     * @param {{inPlace: boolean, from: ?number}} options `from`: the width of what was there until now, in the same place
     */
    show(face, {inPlace = false, from = null} = {}) {
        const keepsButtons = this.isOpen && this._face?.kind === face.kind && face.kind !== 'question' && this._areButtonsIn;
        this._face = face;
        this._hint = this._invitation = '';
        const isReduced = !St.Settings.get().enable_animations, {width, height} = this._measure();
        if (from) this._motion = new Motion({start: now() - 10, fromWidth: from, toWidth: from, reduced: isReduced});
        this._motion = Motion.to(this._motion, now(), width, {height, inPlace, reduced: isReduced});
        this._dress();
        this._move();
        this.actor.show();
        this.actor.reactive = this._scroll.reactive = true;
        if (!keepsButtons) this._bringButtons(face.kind === 'question' ? null : this._motion.start + this._motion.duration - now());
        this._go();
    }

    leave() {
        if (!this.isOpen) return;
        this._motion = Motion.to(this._motion, now(), CAPSULE, {closing: true, reduced: !St.Settings.get().enable_animations});
        this._cancelButtons();
        // What is under it can be clicked from now on.
        this.actor.reactive = this._scroll.reactive = false;
        this._go();
    }

    /** At once: nothing of it is there for the first look at the screen of who asked. */
    vanish() {
        this._clock.stop();
        this._cancelButtons();
        this._motion = this._frame = null;
        this._mark.remove_all_transitions();
        for (const actor of [this.actor, this._drop]) actor.hide();
        this._moved();
    }

    setLevel(level) {
        if (this._face?.state !== 'listening') return;
        this._level = Math.min(1, Math.max(0, Number.isFinite(level) ? level : 0));
        this._mark.queue_repaint();
    }

    // MARK: Under a question

    /** What is wrong with the answer, or what is heard of it. It takes a line of the room of the question, which moves nothing. */
    setHint(text, isHeard) {
        this._hint = text ?? '';
        this._detail.clutter_text.ellipsize = isHeard ? Pango.EllipsizeMode.START : Pango.EllipsizeMode.END;
        this._lay();
    }

    /** How to answer it by voice: only when both fit in a line each. */
    setInvitation(text) {
        this._invitation = text ?? '';
        this._lay();
    }

    scroll(lines) {
        const place = this._scroll.vadjustment;
        place.value += lines * 18;
    }

    /** They come in only when they can be used. */
    offer(isOn) {
        if (isOn) this._bringButtons(0);
        else this._cancelButtons();
    }

    // MARK: Measures

    _group() { return {stop: ['stop'], close: ['close'], retry: ['retry', 'close'], question: ['deny', 'approve']}[this._face.kind] ?? []; }

    _widthOfButtons() {
        const WIDTHS = {stop: 36, close: 36, retry: 124, deny: 110, approve: 100};
        const all = this._group().map(name => WIDTHS[name]);
        return all.reduce((sum, width) => sum + width, 0) + 10 * Math.max(0, all.length - 1);
    }

    /** Whether, under the name of the state, it is seen whole. `isWide`: in a pill as wide as they get, with no button. */
    fitsInLine(text, isWide = false) {
        const room = isWide ? Math.min(MOST_WIDE, this._available) - 58 - 10 : 350 - 58 - 36 - 18;
        return this._size(text, WORDS.detail, -1, false)[0] <= room && !text.includes('\n');
    }

    _size(text, size, width = -1, isBold = true) {
        const layout = this.actor.create_pango_layout(text), font = this.actor.get_theme_node().get_font().copy();
        font.set_absolute_size(size * Pango.SCALE);
        font.set_weight(isBold ? Pango.Weight.SEMIBOLD : Pango.Weight.NORMAL);
        layout.set_font_description(font);
        layout.set_wrap(Pango.WrapMode.WORD_CHAR);
        layout.set_width(width < 0 ? -1 : width * Pango.SCALE);
        return [...layout.get_pixel_size(), layout.get_line_count()];
    }

    /** How wide and how high this face is, with its words where they go. */
    _measure() {
        const {state, title, detail, isMessage, kind} = this._face, buttons = this._widthOfButtons();
        const [wide] = detail ? this._size(detail, WORDS.detail, -1, false) : [0], extra = wide + 68 + buttons;
        const least = {ready: 162, listening: 230, thinking: 190, speaking: 190, acting: 168, asking: 360, interrupted: 220, failed: 232}[state];
        const most = Math.min(MOST_WIDE, this._available);
        let width = detail ? Math.max(least, 350, this._face.isWide ? extra : 0) : least;
        this._size15 = WORDS.size;
        if (kind === 'question') width = Math.max(least, Math.ceil(this._size(title, WORDS.size)[0]) + 68 + buttons + 20);
        else if (isMessage) for (width = 396 + buttons; width < MOST_WIDE && this._size(title, WORDS.small, width - 88 - buttons)[2] > 2;) width += 10;
        // In the middle of the screen, an odd one would put everything between two pixels.
        width = 2 * Math.ceil(Math.min(most, width) / 2);
        const left = kind === 'question' ? 58 : 14 + (state === 'listening' ? METER : MARK) + 12;
        const right = buttons + (kind === 'question' ? 20 : state === 'failed' && buttons ? 18 : 10), room = width - left - right;
        let height = CAPSULE;
        if (isMessage || kind === 'question') {
            // A little smaller when that is all it takes to fit in two lines.
            if (isMessage && this._size(title, WORDS.size, room)[2] > 2 && this._size(title, WORDS.small, room)[2] <= 2) this._size15 = WORDS.small;
            height = Math.min(MOST_HIGH, Math.max(CAPSULE, this._size(title, this._size15, room)[1] + 20));
        }
        this._place = {width, height, left, room};
        return {width, height};
    }

    /** Puts everything of the face in its place. Only its reach and its buttons move with the pill. */
    _lay() {
        if (!this._face) return;
        const {width, height, left, room} = this._place, {title, detail, kind, state} = this._face, isQuestion = kind === 'question';
        const isListening = state === 'listening', wide = isListening ? METER : MARK;
        this._mark.set_position((isQuestion ? 18 : 14) - GLOW, (height - MARK) / 2 - GLOW);
        this._mark.width = wide + 2 * GLOW;
        const fits = (text, size, isBold) => !text.includes('\n') && this._size(text, size, -1, isBold)[0] <= room;
        const line = !isQuestion ? detail ?? '' : this._hint || (this._invitation && fits(title, WORDS.size, true) && fits(this._invitation, WORDS.hint, false) ? this._invitation : '');
        this._detail.text = line;
        this._detail.visible = !!line;
        this._title.text = title;
        const under = line ? this._size('Ag', isQuestion ? WORDS.hint : WORDS.detail, -1, false)[1] + 1 : 0, words = this._size(title, this._size15, this._title.clutter_text.line_wrap ? room : -1)[1];
        const shown = Math.min(words, height - (isQuestion || this._face.isMessage ? 20 : 0) - under), top = Math.round((height - shown - under) / 2);
        this._scroll.set({x: left, y: top, width: room, height: shown});
        this._detail.set({x: left, y: top + shown + 1, width: room});
        this._words.set_size(width, height);
    }

    // MARK: Look

    _paint(area, draw) {
        const context = area.get_context();
        if (this._colours && this._face) draw(context);
        context.$dispose();
    }

    _dress() {
        if (!this._colours || !this._face) return;
        const {state, kind, isMessage} = this._face, isLong = isMessage || kind === 'question';
        this._title.style = `font-weight: 600; font-size: ${this._size15 ?? WORDS.size}px; color: ${css(this._colours.text)};`;
        this._detail.style = `font-size: ${kind === 'question' ? WORDS.hint : WORDS.detail}px; color: ${css(this._colours.detail)};`;
        this._title.clutter_text.set({line_wrap: isLong, ellipsize: isLong ? Pango.EllipsizeMode.NONE : Pango.EllipsizeMode.END});
        this._detail.clutter_text.ellipsize = Pango.EllipsizeMode.END;
        this._scroll.vadjustment.value = 0;
        this._lay();
        if (this._shownMark !== state) {
            this._shownMark = state;
            this._level = 0;
            this._mark.remove_all_transitions();
            this._mark.set({rotation_angle_z: 0, translation_y: 0});
        }
        this._mark.queue_repaint();
    }

    _drawMark(context) {
        const {state} = this._face, isReduced = this._motion?.reduced ?? true, [colour, spread] = this._colours.markShadow;
        const picture = {thinking: c => ring(c, MARK, this._colours), asking: c => symbol(c, 'shield', MARK, this._colours.shield),
            interrupted: c => symbol(c, 'pause', MARK, this._colours.paused), failed: c => symbol(c, 'failed', MARK, this._colours.failed)}[state];
        const draw = target => {
            if (picture) return picture(target);
            if (state !== 'listening') return ribbon(target, MARK);
            const time = now() - this._motion.start, pulse = isReduced ? 0 : this._level * (0.5 + 0.5 * Math.sin(time * 16));
            target.save();
            target.translate(MARK / 2, MARK);
            target.scale(1 - 0.09 * pulse, 1 + 0.14 * pulse);
            target.translate(-MARK / 2, -MARK);
            ribbon(target, MARK);
            target.restore();
            target.translate(MARK + 6, 0);
            target.pushGroup();
            meter(target, MARK, Array.from({length: 7}, (_, i) => barHeight(i, this._level, time, isReduced)), this._colours);
            target.popGroupToSource();
            // Without movement the voice is seen by how strong they are.
            target.paintWithAlpha(isReduced ? 0.25 + 0.75 * this._level : 1);
        };
        // The shadow is the same picture, very small and then made big again, which spreads it.
        const coarse = 2 * spread, [width, height] = [this._mark.width, this._mark.height].map(side => Math.ceil(side / coarse) + 1);
        const small = new Cairo.ImageSurface(Cairo.Format.ARGB32, width, height), inSmall = new Cairo.Context(small);
        inSmall.scale(1 / coarse, 1 / coarse);
        inSmall.translate(GLOW, GLOW);
        draw(inSmall);
        inSmall.$dispose();
        context.save();
        context.scale(coarse, coarse);
        context.setSourceRGBA(...colour);
        context.maskSurface(small, 0, 0);
        context.restore();
        context.translate(GLOW, GLOW);
        draw(context);
    }

    /** What moves by itself. It turns by the clock, not by when it began: another ring goes on from the very same angle. */
    _move() {
        const {state} = this._face, isReduced = this._motion.reduced;
        const go = (property, from, to, duration, mode, options, begun) => {
            if (this._mark.get_transition(property)) return;
            const change = new Clutter.PropertyTransition({property_name: property, duration, progress_mode: mode, repeat_count: -1,
                interval: new Clutter.Interval({value_type: this._mark.find_property(property).value_type}), ...options});
            change.set_from(from);
            change.set_to(to);
            this._mark.add_transition(property, change);
            change.advance(begun);
        };
        if (isReduced) this._mark.remove_all_transitions();
        else if (state === 'thinking') go('rotation-angle-z', 0, 360, TURN_MS, Clutter.AnimationMode.LINEAR, {}, now() * 1000 % TURN_MS);
        else if (state === 'acting') go('translation-y', -SWAY.by, SWAY.by, SWAY.ms / 2, Clutter.AnimationMode.EASE_IN_OUT_SINE, {auto_reverse: true}, SWAY.ms / 4);
    }

    // MARK: Buttons

    _bringButtons(seconds) {
        this._cancelButtons();
        if (seconds === null || !this._group().length) return;
        const bring = () => {
            this._waiting = 0;
            this._areButtonsIn = true;
            for (const name of this._group()) {
                const button = this._buttons[name];
                button.set({opacity: 0, visible: true, reactive: true, can_focus: true});
                button.ease({opacity: 255, duration: BUTTONS_COME_MS, mode: Clutter.AnimationMode.EASE_OUT});
            }
            this._draw();
            return GLib.SOURCE_REMOVE;
        };
        if (seconds <= 0) bring();
        else this._waiting = GLib.timeout_add(GLib.PRIORITY_DEFAULT, Math.ceil(seconds * 1000), bring);
    }

    _cancelButtons() {
        if (this._waiting) GLib.source_remove(this._waiting);
        this._waiting = 0;
        this._areButtonsIn = false;
        for (const button of Object.values(this._buttons)) {
            button.remove_all_transitions();
            button.set({visible: false, reactive: false, can_focus: false});
        }
    }

    // MARK: Movement

    _go() {
        this._step();
        if (this._motion) this._clock.start();
    }

    _step() {
        const motion = this._motion;
        if (now() < motion.start + motion.duration) return this._draw();
        this._clock.stop();
        if (motion.closing) this.vanish();
        else this._draw();
    }

    _draw() {
        const time = now(), motion = this._motion, frame = this._frame = motion.at(time), {width, height} = frame, whole = motion.contentWidth;
        const top = this._edge + this._under;
        this.actor.set({x: this._middle - width / 2, y: top + FALL + frame.offset, width, height, opacity: Math.round(255 * frame.opacity)});
        const isResized = this._body.width !== width || this._body.height !== height;
        this._body.set_size(width, height);
        if (isResized) this._body.queue_repaint();
        for (const shadow of this._shadows) shadow.height = height;
        const [left, right] = this._halves;
        right.x = width - MOST_WIDE;
        left.set_clip(-REACH, -REACH, REACH + width / 2, height + 2 * REACH);
        right.set_clip(MOST_WIDE - width / 2, -REACH, REACH + width / 2, height + 2 * REACH);
        this._words.set({y: (height - this._place.height) / 2, opacity: Math.round(255 * frame.content)});
        this._words.set_size(Math.min(whole, this._place.width), this._place.height);
        const isCut = width < whole - 0.5;
        this._words.set_clip(0, 0, width, this._place.height);
        this._reach.enabled = isCut;
        if (isCut) this._reach.set(whole, width);
        let x = width - 10 - this._widthOfButtons();
        for (const name of this._group()) {
            const button = this._buttons[name];
            button.set_position(x, (height - 36) / 2);
            x += button.width + 10;
        }
        const falling = frame.drop !== null;
        this._drop.visible = falling;
        if (falling) {
            this._drop.set({x: this._middle - DROP.width / 2, y: top, opacity: Math.round(255 * (1 - frame.opacity) * ease(frame.drop / 0.09))});
            this._drop.queue_repaint();
        }
        this._moved();
    }
}
