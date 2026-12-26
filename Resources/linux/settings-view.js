// The Settings window. The program says what each page has, in the lines of `SettingsPage.swift`, and hears what the person
// changes; nothing is decided here. It is a program of its own, there only while the window is open.
import Adw from 'gi://Adw?version=1';
import Gdk from 'gi://Gdk?version=4.0';
import Gio from 'gi://Gio';
import GioUnix from 'gi://GioUnix';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk?version=4.0';
import Pango from 'gi://Pango';
import Cairo from 'cairo';
import PangoCairo from 'gi://PangoCairo';
import {scene} from './settings-scenes.js';
import {palette, ribbon, surface, symbol as pillSymbol} from './look.js';

const SHELL = {width: 864, height: 554, wide: 805, side: 24, inset: 8, groupGap: 18, rowGap: 8, pageTurn: 450};
// Let the controls move to another line before the words become a column of letters.
function wrapping() {
    return new Adw.WrapBox({child_spacing: SHELL.rowGap, line_spacing: SHELL.rowGap, wrap_policy: Adw.WrapPolicy.NATURAL});
}

const APP_ICON = 'dev.versailles.Versailles';
const MARK = 32;

/** Our own drawings for the three action choices: two sheets, one window with a title bar, stacked windows. */
function actionDrawing(kind, chosen) {
    const art = new Gtk.DrawingArea({width_request: 28, height_request: 28, valign: Gtk.Align.CENTER,
        css_classes: ['symbol'], accessible_role: Gtk.AccessibleRole.IMG});
    art.set_draw_func((_w, cr, width, height) => {
        cr.save();
        cr.translate(width / 2, height / 2);
        cr.setSourceRGBA(...(chosen ? [0.663, 0.929, 1, 1] : [0.663, 0.929, 1, .55]));
        cr.setLineWidth(1.3);
        cr.setLineJoin(Cairo.LineJoin.ROUND);
        if (kind === 'paste') {
            for (const [dx, dy] of [[-1.5, -1.5], [1.5, 1.5]]) {
                capsulePath(cr, dx - 4.5, dy - 5.5, 9, 11, 1.5);
                cr.stroke();
            }
            cr.moveTo(3.3, -3.5);
            cr.lineTo(5.7, -3.5);
            cr.stroke();
        } else if (kind === 'foreground') {
            capsulePath(cr, -7, -6, 14, 12, 1.8);
            cr.stroke();
            cr.moveTo(-7, -3);
            cr.lineTo(7, -3);
            cr.stroke();
        } else {
            capsulePath(cr, -6.5, -5.5, 10, 9, 1.5);
            cr.stroke();
            cr.moveTo(-6.5, -2.8);
            cr.lineTo(3.5, -2.8);
            cr.stroke();
            capsulePath(cr, -3.5, -2.5, 10, 9, 1.5);
            cr.fillPreserve();
            cr.setSourceRGBA(0.024, 0.043, 0.11, 1);
            cr.fillPreserve();
            cr.setSourceRGBA(...(chosen ? [0.663, 0.929, 1, 1] : [0.663, 0.929, 1, .55]));
            cr.stroke();
            cr.moveTo(-3.5, 0.2);
            cr.lineTo(6.5, 0.2);
            cr.stroke();
        }
        cr.restore();
    });
    return art;
}

/** The mark of the Dobra, drawn with the shell's ribbon on a transparent GTK picture. */
function ribbonArt(size) {
    const art = new Gtk.DrawingArea({width_request: size, height_request: size, valign: Gtk.Align.CENTER});
    art.set_draw_func((_w, cr, width, height) => {
        cr.save();
        cr.translate((width - height) / 2, 0);
        ribbon(cr, height, true);
        cr.restore();
    });
    return art;
}

function capsulePath(cr, x, y, width, height, radius) {
    const r = Math.max(0, Math.min(radius, width / 2, height / 2));
    cr.newPath();
    for (const [cx, cy, turn] of [[x + width - r, y + r, -1], [x + width - r, y + height - r, 0], [x + r, y + height - r, 1], [x + r, y + r, 2]])
        cr.arc(cx, cy, r, turn * Math.PI / 2, (turn + 1) * Math.PI / 2);
    cr.closePath();
}
const TONES = {ok: 'success', bad: 'error', plain: 'dim-label'};
/** What a button without words draws: `SettingsLine.Icon` has the characters of the icon font of Windows. */
const DRAWINGS = {
    '\uE74A': 'go-up-symbolic', '\uE74B': 'go-down-symbolic', '\uE70F': 'document-edit-symbolic', '\uE74D': 'user-trash-symbolic', '\uE710': 'list-add-symbolic',
};
/** These take the whole width, under the words of their row. */
const WIDE = new Set(['paragraph', 'preview', 'search', 'scene', 'themePreview']);
const pt = (GLib.get_language_names()[0] ?? '').startsWith('pt');

const output = new GioUnix.OutputStream({fd: 1, close_fd: false});
/** `id`, a tab and the value, as the program expects them, in one line of JSON. */
const say = (id, value = '') => output.write_all(new TextEncoder().encode(`${JSON.stringify(`${id}\t${value}`)}\n`), null);

/** The pages of a description: each with groups, each group with rows, each row with its controls. In the setup there is one page, the
 *  step, with its story over it and a footer. */
function read(description) {
    const window = {title: '', at: '', pages: [], setup: null, footer: []};
    let page, group, row, last;
    const newGroup = (title = '') => page.groups.push(group = {title, rows: [], notes: [], extra: []});
    for (const line of description.split('\n')) {
        const [kind, ...fields] = line.split('\t');
        switch (kind) {
        case 'window': [window.title, window.at = ''] = fields; break;
        case 'setup': {
            const [step, of, label, width, title, body, detail] = fields;
            window.setup = {step: Number(step), of: Number(of), label, width: Number(width), title, body, detail};
            window.pages.push(page = {id: `setup${step}`, title: window.title, detail: '', groups: [], story: window.setup});
            group = row = null;
            break;
        }
        case 'footer_button': case 'footer_status': case 'footer_hint': window.footer.push({kind, fields}); break;
        case 'page':
            window.pages.push(page = {id: fields[0], title: fields[1], detail: fields[2] ?? '', groups: []});
            group = row = null;
            break;
        case 'group': newGroup(fields[0]); row = null; break;
        case 'row':
            if (!group) newGroup();
            group.rows.push(row = {kind, title: fields[0], detail: fields[1] ?? '', controls: []});
            break;
        case 'option':
            if (!group) newGroup();
            group.rows.push({kind, id: fields[0], value: fields[1], on: fields[2] === '1', title: fields[3], detail: fields[4], badge: fields[5], sample: fields[6], word: fields[7], controls: []});
            row = null;
            break;
        case 'note':
            if (!group) newGroup();
            group.notes.push(fields[0]);
            row = null;
            break;
        case 'item': last.items.push({value: fields[0], title: fields[1]}); break;
        case '': break;
        default: {
            if (!group) newGroup();
            const extraFields = kind === 'option' && fields[6] ? [...fields.slice(0, 7), ...fields[7].split('\u001F'), 'themePreview'] : null;
            const control = last = {kind, fields: extraFields ?? fields, items: []};
            // Without a row of its own it goes beside the title of the group.
            if (WIDE.has(kind)) group.rows.push(control);
            else if (row) row.controls.push(control);
            else group.extra.push(control);
        }
        }
    }
    return window;
}

const CONTROLS = {
    switch([id, on, off]) {
        const control = new Gtk.Switch({active: on === '1', valign: Gtk.Align.CENTER, sensitive: off !== 'off'});
        control.connect('notify::active', () => say(id, control.active ? '1' : '0'));
        return control;
    },

    list([id, value, width], items) {
        const control = Gtk.DropDown.new_from_strings(items.map(i => i.title));
        control.set({valign: Gtk.Align.CENTER, width_request: Math.min(220, Number(width)), enable_search: false});
        control.selected = Math.max(0, items.findIndex(i => i.value === value));
        control.get_first_child().focus_on_click = false;
        control.connect('notify::selected', () => say(id, items[control.selected]?.value ?? ''));
        return control;
    },

    text([id, value, width, hint]) {
        const control = new Gtk.Entry({text: value, placeholder_text: hint, valign: Gtk.Align.CENTER, width_request: Math.min(220, Number(width))});
        sendWhenDone(control, id, value);
        return control;
    },

    secret([id, typed, hint]) {
        const control = new Gtk.PasswordEntry({placeholder_text: hint, show_peek_icon: true, valign: Gtk.Align.CENTER, width_request: 220});
        // What was typed is not said back to this window: it stays in the field, and nowhere else.
        if (typed === '1') control.text = secrets.get(id) ?? '';
        control.connect('changed', () => secrets.set(id, control.text));
        sendWhenDone(control, id, control.text);
        return control;
    },

    button([id, title, look, off, drawing]) {
        const control = new Gtk.Button({valign: Gtk.Align.CENTER, sensitive: off !== 'off'});
        if (look === 'icon') {
            control.set({icon_name: DRAWINGS[drawing], tooltip_text: title, css_classes: ['flat']});
            control.update_property([Gtk.AccessibleProperty.LABEL], [title]);
        } else {
            control.label = title;
        }
        if (look === 'main') control.add_css_class('suggested-action');
        if (look === 'link' && !['provider.keyPage:jev', 'provider.keyPage:gemini-decision', 'provider.keyPage:opencode-decision', 'provider.keyPage:quebragalho-decision'].includes(id)) control.add_css_class('link');
        control.connect('realize', () => { if (look === 'link') control.set_state_flags(0, false); });
        if (['provider.keyPage:jev', 'provider.keyPage:gemini-decision', 'provider.keyPage:opencode-decision', 'provider.keyPage:quebragalho-decision'].includes(id))
            control.add_css_class('inline-link');
        if (id === 'provider.add' || id === 'general.welcome') {
            control.add_css_class('add');
            control.tooltip_text = title;
            control.update_property([Gtk.AccessibleProperty.LABEL], [title]);
            const mark = new Gtk.Box({css_classes: ['symbol'], halign: Gtk.Align.CENTER, valign: Gtk.Align.CENTER});
            mark.append(new Gtk.Image({icon_name: 'list-add-symbolic'}));
            control.child = mark;
        }
        if (id === 'voice.credit') control.add_css_class('underlined');
        if (id === 'confirm.restore' || id === 'permission.check') control.add_css_class('pill-button');
        if (look === 'pill') {
            control.add_css_class('add');
            control.tooltip_text = title;
            control.update_property([Gtk.AccessibleProperty.LABEL], [title]);
            const mark = new Gtk.Box({css_classes: ['symbol'], halign: Gtk.Align.CENTER, valign: Gtk.Align.CENTER});
            mark.append(new Gtk.Image({icon_name: 'list-add-symbolic', css_classes: ['add-mark']}));
            control.child = mark;
        }
        control.add_css_class('command');
        if (control.child instanceof Gtk.Label) control.child.wrap = true;
        control.connect('clicked', () => {
            // The field being typed in is said before the button that saves it.
            finishTyping();
            say(id);
        });
        return control;
    },

    recorder([id, title, recording]) {
        const control = new Gtk.ToggleButton({label: title, valign: Gtk.Align.CENTER, css_classes: ['command']});
        const keys = new Gtk.EventControllerKey({propagation_phase: Gtk.PropagationPhase.CAPTURE});
        control.connect('toggled', () => {
            control.label = control.active ? recording : title;
            // The keys the system already uses do what they do and do not come here: holding them back takes a question of GNOME.
            if (control.active) control.grab_focus();
        });
        keys.connect('key-pressed', (_c, key, code, state) => {
            if (!control.active) return false;
            const held = [[Gdk.ModifierType.ALT_MASK, 1], [Gdk.ModifierType.CONTROL_MASK, 2], [Gdk.ModifierType.SHIFT_MASK, 4], [Gdk.ModifierType.SUPER_MASK, 8]]
                .reduce((sum, [mask, value]) => state & mask ? sum + value : sum, 0);
            if (key === Gdk.KEY_Escape && !held) {
                control.active = false;
                return true;
            }
            if (/^(Shift|Control|Alt|Super|Meta|Hyper|ISO_|Caps|Num)/.test(Gdk.keyval_name(key) ?? '')) return true;
            control.active = false;
            // The key without Shift: Shift+1 is not "!".
            const [, plain] = Gdk.Display.get_default().translate_key(code, 0, 0);
            say(id, `${held},${Gdk.keyval_to_lower(plain || key)}`);
            return true;
        });
        control.add_controller(keys);
        return control;
    },

    status([tone, text]) {
        // Two words by themselves are never cut in two lines.
        const control = new Gtk.Label({label: text, wrap: text.length > 20, valign: Gtk.Align.CENTER, xalign: 1, max_width_chars: 36});
        control.add_css_class(TONES[tone] ?? 'dim-label');
        return control;
    },

    progress([percent]) {
        return new Gtk.ProgressBar({fraction: Number(percent) / 100, valign: Gtk.Align.CENTER, width_request: 140});
    },

    level() {
        return new Gtk.LevelBar({max_value: 100, valign: Gtk.Align.CENTER, width_request: 160, css_classes: ['versailles-level']});
    },

    /** Text of many lines, which come here as one. */
    paragraph([id, value, lines, hint]) {
        const text = new Gtk.TextView({wrap_mode: Gtk.WrapMode.WORD_CHAR, accepts_tab: false, left_margin: 10, right_margin: 10, top_margin: 8, bottom_margin: 8});
        text.buffer.text = inLines(value);
        const words = new Gtk.Label({label: hint, xalign: 0, yalign: 0, wrap: true, can_target: false, margin_start: 11, margin_top: 9, css_classes: ['dim-label']});
        const showHint = () => { words.visible = !!hint && !text.buffer.text; };
        text.buffer.connect('changed', showHint);
        showHint();
        sendWhenDone(text, id, text.buffer.text, text.buffer);
        const all = new Gtk.Overlay({child: new Gtk.ScrolledWindow({child: text, min_content_height: Number(lines) * 22 + 16, css_classes: ['card']})});
        all.add_overlay(words);
        all.versaillesKeyboard = text;
        return all;
    },

    /** The pill of the theme, with the ribbon and the stop button of the real Dobra. */
    themePreview([theme, word, sample]) {
        const art = new Gtk.DrawingArea({width_request: 178, height_request: 80, halign: Gtk.Align.END, valign: Gtk.Align.CENTER,
            css_classes: ['pill-preview'], accessible_role: Gtk.AccessibleRole.IMG});
        art.update_property([Gtk.AccessibleProperty.LABEL], [word]);
        const dark = Adw.StyleManager.get_default().dark, high = Adw.StyleManager.get_default().high_contrast;
        const chosen = palette({theme, isDesktopDark: dark, hasContrast: high});
        const colours = palette({theme: sample ?? theme, isDesktopDark: dark, hasContrast: high});
        const backdropPalette = palette({theme: dark ? 'dark' : 'light', isDesktopDark: dark, hasContrast: high});
        art.set_draw_func((_w, cr, width, height) => {
            cr.setSourceRGBA(0, 0, 0, 0);
            cr.paintWithAlpha(0);
            const scale = Math.min(1, width / 178);
            cr.save();
            cr.translate((width - 178 * scale) / 2, (height - 80 * scale) / 2);
            cr.scale(scale, scale);
            surface(cr, 178, 80, backdropPalette, 24);
            cr.save();
            capsulePath(cr, 16, 16, 146, 48, 24);
            cr.clip();
            const grad = new Cairo.LinearGradient(16, 16, 162, 64);
            grad.addColorStopRGBA(0, 0.51, 0.77, 1, .55);
            grad.addColorStopRGBA(.55, 0.72, 0.65, 1, .55);
            grad.addColorStopRGBA(1, 0.63, 0.56, 1, .65);
            cr.setSource(grad);
            cr.paint();
            cr.restore();
            cr.translate(16, 16);
            surface(cr, 146, 48, colours, 24);
            cr.save();
            cr.rectangle(0, 0, 146, 24);
            cr.clip();
            ribbon(cr, MARK, true);
            cr.restore();
            cr.save();
            cr.rectangle(0, 0, 72, 24);
            cr.clip();
            ribbon(cr, MARK, true);
            cr.restore();
            const layout = PangoCairo.create_layout(cr);
            const face = Pango.FontDescription.from_string('Sans Medium');
            face.set_absolute_size(15 * Pango.SCALE);
            layout.set_font_description(face);
            layout.set_text(word, -1);
            const [labelWidth, labelHeight] = layout.get_pixel_size();
            cr.setSourceRGBA(...chosen.text);
            cr.moveTo(42, 24 - labelHeight / 2 + 10);
            PangoCairo.show_layout(cr, layout);
            cr.translate(114, 0);
            pillSymbol(cr, 'stop', 22, chosen.text);
            cr.restore();

        });
        return art;
    },

    preview([value, lines]) {
        const text = new Gtk.TextView({
            editable: false, cursor_visible: false, monospace: true, wrap_mode: Gtk.WrapMode.WORD_CHAR, accepts_tab: false,
            left_margin: 10, right_margin: 10, top_margin: 8, bottom_margin: 8,
        });
        text.buffer.text = inLines(value);
        return new Gtk.ScrolledWindow({child: text, min_content_height: Number(lines) * 20 + 16, css_classes: ['card']});
    },

    /** The window finds by itself. What comes back is the choice, or that Esc gave it up. */
    search([id, value, hint, of, none, rows], items) {
        const field = new Gtk.SearchEntry({placeholder_text: hint, text: searches.get(id) ?? '', search_delay: 0});
        const count = new Gtk.Label({xalign: 0, css_classes: ['dim-label', 'caption']});
        const list = new Gtk.ListBox({selection_mode: Gtk.SelectionMode.SINGLE, css_classes: ['boxed-list']});
        for (const item of items) {
            const row = new Adw.ActionRow({title: item.title, use_markup: false, activatable: true});
            row.versaillesItem = {...item, plain: plain(`${item.title} ${item.value}`)};
            if (item.value === value) row.add_suffix(new Gtk.Image({icon_name: 'object-select-symbolic'}));
            list.append(row);
        }
        let wanted = [], first = null;
        list.set_filter_func(row => wanted.every(word => row.versaillesItem.plain.includes(word)));
        const find = () => {
            wanted = plain(field.text).split(/\s+/).filter(Boolean);
            searches.set(id, field.text);
            list.invalidate_filter();
            const found = items.map((_i, place) => list.get_row_at_index(place)).filter(row => wanted.every(word => row.versaillesItem.plain.includes(word)));
            first = found[0] ?? null;
            count.label = found.length ? `${found.length} ${of} ${items.length}` : none;
        };
        const choose = row => {
            if (!row) return;
            searches.delete(id);
            say(id, row.versaillesItem.value);
        };
        field.connect('search-changed', find);
        field.connect('activate', () => choose(first));
        field.connect('stop-search', () => {
            searches.delete(id);
            say(`${id}.close`);
        });
        list.connect('row-activated', (_l, row) => choose(row));
        find();
        const all = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 8});
        all.append(field);
        all.append(count);
        all.append(new Gtk.ScrolledWindow({child: list, hscrollbar_policy: Gtk.PolicyType.NEVER, min_content_height: Math.min(Number(rows), items.length) * 51}));
        all.versaillesKeyboard = field;
        return all;
    },

    scene(fields) { return scene(fields, ribbonArt); },

    keys(names) {
        const control = new Gtk.Box({spacing: 4, valign: Gtk.Align.CENTER});
        for (const name of names) {
            const key = new Gtk.Label({label: name});
            key.add_css_class('versailles-key');
            control.append(key);
        }
        return control;
    },
};

/** The bar as a theme draws it, with a word in it. */
function pill(theme, word) {
    return new Gtk.Label({label: word, valign: Gtk.Align.CENTER, css_classes: ['versailles-pill', theme]});
}

const inLines = text => text.replaceAll('\u001F', '\n');
/** As people search: without accents, and without minding the capitals. */
const plain = text => text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();

const secrets = new Map(), searches = new Map();
let typing = null;

function finishTyping() {
    const done = typing;
    typing = null;
    done?.();
}

/** A field is said once, when the person leaves it. `words`: where its text is. */
function sendWhenDone(control, id, first, words = control) {
    let said = first;
    const send = () => {
        if (words.text === said) return;
        said = words.text;
        say(id, said);
    };
    words.connect('changed', () => {
        if (typing !== send) finishTyping();
        typing = send;
    });
    // Enter begins another line in a text of many.
    if (words === control) control.connect('activate', finishTyping);
    const focus = new Gtk.EventControllerFocus();
    focus.connect('leave', () => { if (typing === send) finishTyping(); });
    control.add_controller(focus);
}

export class Settings {
    constructor(app) {
        this.stack = new Gtk.Stack({transition_duration: SHELL.pageTurn});
        this.tabs = new Gtk.Box({spacing: 1, halign: Gtk.Align.CENTER, accessible_role: Gtk.AccessibleRole.TAB_LIST, css_classes: ['tabs']});
        this.strip = new Gtk.ScrolledWindow({
            child: this.tabs, vscrollbar_policy: Gtk.PolicyType.NEVER, hscrollbar_policy: Gtk.PolicyType.AUTOMATIC,
            css_classes: ['strip'],
        });
        this.strip.get_child().scroll_to_focus = true;
        this.tabs.connect('map', () => {
            const current = this.buttons.get(this.stack.visible_child_name);
            if (current) this.strip.get_child().scroll_to(current, null);
        });
        this.main = new Adw.ToolbarView({content: this.stack});
        this.main.add_top_bar(new Adw.HeaderBar());
        this.main.add_top_bar(this.strip);
        this.steps = new Gtk.Stack({transition_duration: SHELL.pageTurn, hhomogeneous: false, vhomogeneous: false});
        this.footer = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 9, css_classes: ['footer']});
        this.setup = new Adw.ToolbarView({content: this.steps, css_classes: ['welcome']});
        const header = new Adw.HeaderBar({title_widget: new Gtk.Box(), css_classes: ['welcome-header']});
        header.pack_start(ribbonArt(32));
        header.pack_start(new Gtk.Label({label: 'Versailles', css_classes: ['brand']}));
        this.progress = new Gtk.Box({spacing: 6, valign: Gtk.Align.CENTER, accessible_role: Gtk.AccessibleRole.GROUP});
        header.pack_end(this.progress);
        this.setup.add_top_bar(header);
        this.setup.add_bottom_bar(this.footer);
        this.window = new Adw.ApplicationWindow({
            application: app, default_width: SHELL.width, default_height: SHELL.height, content: this.main,
            icon_name: APP_ICON,
        });
        this.window.add_css_class('versailles');
        const theme = Adw.StyleManager.get_default(), system = Gtk.Settings.get_default();
        const follow = (source, key, name, enabled) => {
            const update = () => {
                if (enabled()) this.window.add_css_class(name);
                else this.window.remove_css_class(name);
            };
            const signal = source.connect('notify::' + key, update);
            this.window.connect('close-request', () => { source.disconnect(signal); return false; });
            update();
        };
        follow(theme, 'dark', 'night', () => theme.dark);
        follow(theme, 'high-contrast', 'contrast', () => theme.high_contrast);
        follow(system, 'gtk-enable-animations', 'motion', () => system.gtk_enable_animations);
        this.window.connect('notify::is-active', () => { if (this.window.is_active) say('window.activated'); });
        // While the pointer is over it, or the keyboard on one of its buttons, the last step of the setup does not leave by itself.
        const pointer = new Gtk.EventControllerMotion();
        this.isHeld = false;
        const look = () => {
            const held = pointer.contains_pointer || this.window.focus_visible && this.window.focus_widget instanceof Gtk.Button;
            if (held !== this.isHeld) say('held', (this.isHeld = held) ? '1' : '0');
        };
        pointer.connect('notify::contains-pointer', look);
        this.window.add_controller(pointer);
        for (const of of ['focus-visible', 'focus-widget']) this.window.connect(`notify::${of}`, look);
        this.window.connect('close-request', () => {
            finishTyping();
            say('window.closed');
            return false;
        });
        this.drawn = new Map();
        this.controls = new Map();
        this.buttons = new Map();
        const narrow = new Adw.Breakpoint({condition: Adw.BreakpointCondition.parse(`max-width: ${SHELL.wide - 1}sp`)});
        const resize = compact => {
            this.compact = compact;
            if (compact) this.setup.add_css_class('compact');
            else this.setup.remove_css_class('compact');
            for (const page of this.drawn.values()) page.layout?.(compact);
        };
        narrow.connect('apply', () => resize(true));
        narrow.connect('unapply', () => resize(false));
        this.window.set_size_request(320, 300);
        this.window.add_breakpoint(narrow);
    }

    choose(id) {
        const tab = this.buttons.get(id);
        if (!tab) return;
        const before = this.stack.visible_child_name;
        if (before && before !== id) say('window.section', id);
        this.stack.set_visible_child_full(id, this.stack.get_mapped() ? Gtk.StackTransitionType.ROTATE_LEFT_RIGHT : Gtk.StackTransitionType.NONE);
        if (this.tabs.get_mapped()) this.strip.get_child().scroll_to(tab, null);
    }

    show(description, section) {
        const told = read(description);
        this.window.title = told.title;
        if (told.setup) {
            this.showStep(told);
            return;
        }
        if (this.window.content !== this.main) this.window.content = this.main;
        const names = told.pages.map(p => p.id + p.title).join();
        if (names !== this.names) {
            this.names = names;
            for (const button of this.buttons.values()) this.tabs.remove(button);
            this.buttons.clear();
            for (const {id, title} of told.pages) {
                const tab = new Gtk.ToggleButton({label: title, group: this.tabs.get_first_child(), accessible_role: Gtk.AccessibleRole.TAB});
                tab.connect('toggled', () => {
                    tab.update_state([Gtk.AccessibleState.SELECTED], [Number(tab.active)]);
                    if (tab.active) this.choose(id);
                });
                this.buttons.set(id, tab);
                this.tabs.append(tab);
            }
        }
        for (const page of told.pages) this.draw(page, this.stack);
        const now = section || this.stack.visible_child_name || told.pages[0]?.id;
        const tab = this.buttons.get(now);
        if (tab) tab.active = true;
        this.goTo(told.at);
    }

    /** One step of the setup takes the whole window. */
    showStep({setup, pages: [page], footer, at}) {
        const isNew = this.window.content !== this.setup;
        if (isNew) this.window.content = this.setup;
        if (this.progressLabel !== setup.label) {
            this.progressLabel = setup.label;
            this.progress.update_property([Gtk.AccessibleProperty.LABEL], [setup.label]);
            while (this.progress.get_first_child()) this.progress.remove(this.progress.get_first_child());
            for (let i = 1; i <= setup.of; i++) {
                const dot = new Gtk.Box({css_classes: ['dot']});
                if (i <= setup.step) dot.add_css_class('reached');
                if (i === setup.step) dot.add_css_class('current');
                this.progress.append(dot);
            }
        }
        this.draw(page, this.steps);
        const before = this.steps.visible_child_name;
        this.steps.set_visible_child_full(page.id, isNew || before === page.id ? Gtk.StackTransitionType.NONE : Gtk.StackTransitionType.ROTATE_LEFT_RIGHT);
        const text = JSON.stringify(footer);
        if (text !== this.footerText) {
            this.footerText = text;
            this.drawFooter(footer);
        }
        this.goTo(at);
    }

    drawFooter(lines) {
        const held = this.held;
        while (this.footer.get_first_child()) this.footer.remove(this.footer.get_first_child());
        const bar = wrapping(), start = new Gtk.Box({spacing: 5, hexpand: true, valign: Gtk.Align.CENTER});
        bar.child_spacing = 14;
        bar.append(start);
        for (const {kind, fields} of lines) {
            if (kind === 'footer_button') {
                const [id, title, look, off, side] = fields;
                const button = this.control({kind: 'button', fields: [id, title, look, off]});
                if (id === 'welcome.back') {
                    button.label = '';
                    button.add_css_class('back');
                    button.tooltip_text = title;
                    button.update_property([Gtk.AccessibleProperty.LABEL], [title]);
                    button.child = new Gtk.Image({icon_name: 'go-previous-symbolic', valign: Gtk.Align.CENTER});
                } else if (look === 'main' && id !== 'welcome.close') {
                    const label = new Gtk.Box({spacing: 13, halign: Gtk.Align.CENTER});
                    label.append(new Gtk.Label({label: title, wrap: title.length > 20}));
                    label.append(new Gtk.Image({icon_name: 'go-next-symbolic', valign: Gtk.Align.CENTER, css_classes: ['symbol']}));
                    button.child = label;
                    button.add_css_class('next');
                    button.update_property([Gtk.AccessibleProperty.LABEL], [title]);
                } else if (id === 'welcome.close') {
                    button.add_css_class('close');
                }
                (side === 'left' ? start : bar).append(button);
            } else if (kind === 'footer_status') {
                const status = this.control({kind: 'status', fields});
                status.set({wrap: true, xalign: 0, max_width_chars: -1});
                this.footer.append(status);
            } else {
                const [text, ...keys] = fields;
                start.append(CONTROLS.keys(keys));
                start.append(new Gtk.Label({label: text, wrap: true, css_classes: ['dim-label']}));
            }
        }
        this.footer.append(bar);
        if (held && this.controls.get(held.name)?.is_ancestor(this.footer)) this.controls.get(held.name).grab_focus();
    }

    /** What the person just did put this control here, or is about it. */
    goTo(name) {
        const control = name && this.controls.get(name);
        if (control) (control.versaillesKeyboard ?? control).grab_focus();
    }

    showLevel(percent) {
        const bar = this.controls.get('level');
        if (bar) bar.value = percent;
    }

    /** The control that has the keyboard, and what is selected in it. Null for none of a page. */
    get held() {
        let control = this.window.focus_widget;
        while (control && this.controls.get(control.name) !== control) control = control.get_parent();
        return control && {name: control.name, selected: control.get_selection_bounds?.() ?? null};
    }

    /** A page is built again only when it says something else, and stays where the person had it, the keyboard included. */
    draw(page, stack) {
        const text = JSON.stringify(page), last = this.drawn.get(page.id);
        if (last?.text === text) return;
        const lastControls = new Map(this.controls);
        // What is being typed stays, and so does an open list: the program hears of it when the person is done.
        const isBusy = typing || this.window.focus_widget?.get_ancestor(Gtk.Popover);
        if (last && isBusy && stack.visible_child_name === page.id) {
            last.text = '';
            return;
        }
        const place = last ? (last.widget.get_child()?.vadjustment.value ?? last.widget.vadjustment.value) : 0, held = this.held;
        const inside = new Gtk.Box({spacing: SHELL.groupGap, orientation: Gtk.Orientation.VERTICAL,
            margin_top: SHELL.inset, margin_bottom: SHELL.inset, margin_start: SHELL.side, margin_end: SHELL.side});
        const cards = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: SHELL.groupGap, hexpand: true});
        let layout;
        if (page.story) {
            const story = this.story(page.story);
            // A long list of providers must not push its heading below the first screen.
            const column = new Gtk.Box({valign: Gtk.Align.START});
            column.append(story);
            inside.append(column);
            cards.valign = Gtk.Align.CENTER;
            layout = compact => {
                inside.set({orientation: compact ? Gtk.Orientation.VERTICAL : Gtk.Orientation.HORIZONTAL,
                    spacing: compact ? 20 : 28, margin_start: compact ? SHELL.side : 48, margin_end: compact ? SHELL.side : 48,
                    height_request: compact ? -1 : 368});
                column.height_request = compact ? -1 : 368;
                story.set({width_request: compact ? -1 : page.story.width, hexpand: !!compact});
            };
            layout(this.compact);
        }
        if (page.detail) cards.append(new Gtk.Label({label: page.detail, wrap: true, xalign: 0, css_classes: ['dim-label']}));
        for (const group of page.groups) cards.append(this.group(group));
        inside.append(cards);
        const widget = new Gtk.ScrolledWindow({child: inside, hscrollbar_policy: Gtk.PolicyType.NEVER});
        const visible = stack.visible_child_name;
        let layer = widget;
        if (!page.story) {
            const close = this.known(CONTROLS.button(['settings.close', pt ? 'Fechar' : 'Close', 'main', '']), 'settings.close');
            close.add_css_class('close');
            layer = new Gtk.Overlay({child: widget});
            layer.add_overlay(close);
            close.set({halign: Gtk.Align.END, valign: Gtk.Align.END, margin_end: SHELL.side, margin_bottom: 16});
            const follow = () => {
                const v = widget.vadjustment;
                close.visible = v.value + v.page_size >= v.upper - 2;
            };
            widget.connect('notify::vadjustment', () => { widget.vadjustment.connect('changed', follow); follow(); });
            widget.vadjustment.connect('value-changed', follow);
        }
        if (last) {
            stack.remove(last.widget);
            for (const [name, control] of lastControls) if (this.controls.get(name) === control && !control.is_ancestor(widget) && !control.is_ancestor(stack)) this.controls.delete(name);
        }
        stack.add_named(layer, page.id);
        if (visible && stack.get_child_by_name(visible)) stack.visible_child_name = visible;
        this.drawn.set(page.id, {text, widget: layer, layout});
        const again = held && visible === page.id && this.controls.get(held.name);
        if (again) {
            (again.versaillesKeyboard ?? again).grab_focus();
            if (held.selected) again.select_region?.(held.selected[1], held.selected[2]);
        }
        if (place) GLib.idle_add(GLib.PRIORITY_LOW, () => {
            widget.vadjustment.value = place;
            return GLib.SOURCE_REMOVE;
        });
    }

    control({kind, fields, items}) {
        const control = CONTROLS[kind]?.(fields, items) ?? null;
        return control && this.known(control, kind === 'level' ? kind : fields[0]);
    }

    story({step, width, title, body, detail}) {
        const story = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 17, valign: Gtk.Align.CENTER, css_classes: ['story']});
        const line = (label, style) => new Gtk.Label({label, wrap: true, wrap_mode: Pango.WrapMode.WORD_CHAR,
            xalign: 0, max_width_chars: 1, css_classes: [style]});
        const heading = line(title, step === 1 ? 'hero' : width < 260 ? 'short-title' : 'step-title');
        heading.accessible_role = Gtk.AccessibleRole.HEADING;
        story.append(heading);
        story.append(line(body, step === 1 ? 'intro' : 'body-copy'));
        if (detail) story.append(line(detail, 'detail'));
        return story;
    }

    /** A click leaves the keyboard where it is: what was typed is said by the click itself, and not between the press and the
     *  release, when the page would be built again under the mouse. */
    known(control, name) {
        control.name = name;
        if (control instanceof Gtk.Button || control instanceof Gtk.CheckButton) control.focus_on_click = false;
        this.controls.set(name, control);
        return control;
    }

    group({title, rows, notes, extra}) {
        const group = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: SHELL.rowGap});
        if (title || extra.length) {
            const header = wrapping();
            header.append(new Gtk.Label({label: title, wrap: true, xalign: 0, hexpand: true,
                accessible_role: Gtk.AccessibleRole.HEADING, css_classes: ['heading']}));
            for (const control of extra.map(c => this.control(c)).filter(Boolean)) header.append(control);
            group.append(header);
        }
        const choices = new Map();
        const fromPermissions = rows.some(r => (r.controls ?? []).some(c => c.kind === 'status' && c.fields[1] === (pt ? 'Liberado' : 'Allowed')));
        for (const row of rows) {
            if (WIDE.has(row.kind)) {
                const control = this.control(row);
                group.append(control);
                continue;
            }
            const content = wrapping();
            const line = new Gtk.ListBoxRow({child: content, activatable: false, focusable: false});
            const words = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 2, hexpand: true, valign: Gtk.Align.CENTER});
            const heading = new Gtk.Box({spacing: 6});
            if (row.title) {
                heading.append(new Gtk.Label({label: row.title, wrap: true, wrap_mode: Pango.WrapMode.WORD_CHAR, xalign: 0, max_width_chars: row.title.length > 36 ? 90 : 28, css_classes: ['row-title']}));
                words.append(heading);
            }
            if (row.detail) words.append(new Gtk.Label({label: row.detail, wrap: true, wrap_mode: Pango.WrapMode.WORD_CHAR, max_width_chars: 28, xalign: 0, css_classes: ['detail']}));
            let toggle;
            const suffix = [];
            if (row.kind === 'option') {
                const check = new Gtk.CheckButton({active: row.on, valign: Gtk.Align.CENTER, group: choices.get(row.id) ?? null});
                const checkWrap = new Gtk.Box({valign: Gtk.Align.CENTER, halign: Gtk.Align.CENTER, css_classes: ['choice-dot']});
                checkWrap.append(check);
                const mark = new Gtk.Image({icon_name: 'object-select-symbolic', valign: Gtk.Align.CENTER, halign: Gtk.Align.CENTER, css_classes: ['choice-mark']});
                const overlay = new Gtk.Overlay({child: checkWrap});
                overlay.add_overlay(mark);
                const show = () => { mark.visible = check.active; checkWrap.set({css_classes: check.active ? ['choice-dot', 'chosen'] : ['choice-dot']}); };
                check.connect('notify::active', show);
                show();
                content.append(this.known(overlay, row.id + row.value));
                if (!choices.has(row.id)) choices.set(row.id, check);
                check.connect('toggled', () => { if (check.active) say(row.id, row.value); });
                toggle = check;
                if (row.badge) heading.append(new Gtk.Label({label: row.badge, valign: Gtk.Align.CENTER, css_classes: ['badge']}));
                const actionIcon = {fastTyping: 'input-keyboard', paste: '', foreground: '', background: ''}[row.value];
                if (actionIcon) suffix.push(new Gtk.Image({icon_name: actionIcon + '-symbolic', valign: Gtk.Align.CENTER, css_classes: ['symbol']}));
                else if (row.sample) suffix.push(CONTROLS.themePreview([row.sample, row.word, row.sample]));
                else if (['paste', 'foreground', 'background'].includes(row.value)) suffix.push(actionDrawing(row.value, row.on));
            }
            if (fromPermissions && row.kind === 'row') {
                const ok = (row.controls ?? []).some(c => c.kind === 'status' && c.fields[0] === 'ok');
                if (ok) {
                    const mark = new Gtk.Box({css_classes: ['symbol', 'permission-check'], valign: Gtk.Align.CENTER});
                    mark.append(new Gtk.Image({icon_name: 'object-select-symbolic'}));
                    content.append(mark);
                }
            }
            const trailing = [], prefix = [], right = [];
            for (const control of row.controls.map(c => this.control(c)).filter(Boolean)) {
                if (row.title && !(control instanceof Gtk.Button) && control.tooltip_text == null) control.update_property?.([Gtk.AccessibleProperty.LABEL], [row.title]);
                if (control instanceof Gtk.Switch) trailing.push(control);
                else if (control.get_css_classes().includes('inline-link')) prefix.push(control);
                else if (fromPermissions && control instanceof Gtk.Label) { control.wrap = false; control.max_width_chars = -1; right.push(control); }
                else trailing.push(control);
            }
            const leadingSwitch = trailing[0];
            if (leadingSwitch && (group.id === 'general' || group.id === 'voice' || group.id === 'privacy')) {
                content.append(leadingSwitch);
                trailing.shift();
            }
            for (const control of prefix) content.append(control);
            if (row.kind === 'option' && (group.id === 'permissions' || group.id === 'voice')) content.append(words);
            else if (row.title || row.detail) content.append(words);
            if (row.kind === 'option' && (group.id === 'permissions' || group.id === 'voice')) {
                for (const sample of suffix) content.append(sample);
            }
            if (trailing.some(c => c instanceof Gtk.Switch) && (group.id === 'confirmations' || rows.some(r => (r.controls ?? []).some(c => c.kind === 'switch' && c.fields[0].startsWith('confirm.'))))) {
                content.append(new Gtk.Label({label: '', hexpand: true}));
                const ask = new Gtk.Label({label: pt ? 'Perguntar antes' : 'Ask before', valign: Gtk.Align.CENTER, xalign: 1, css_classes: ['row-title']});
                content.append(ask);
            }
            for (const sample of row.kind === 'option' && (group.id === 'permissions' || group.id === 'voice') ? [] : suffix) content.append(sample);
            const after = new Gtk.Box({spacing: 8, halign: Gtk.Align.END, hexpand: true, valign: Gtk.Align.CENTER});
            for (const control of [...right, ...trailing]) after.append(control);
            if (right.length || trailing.length) content.append(after);
            if (leadingSwitch) toggle = leadingSwitch;
            const picked = row.kind === 'option' || row.controls.some(c => c.kind === 'switch' && c.fields[0].startsWith('confirm.'));
            const plain = group.id === 'permissions' || /permission\./.test(row.controls.map(c => c.fields[0]).join()) || fromPermissions;
            line.add_css_class(plain ? 'permission' : picked ? 'choice' : 'surface');
            if (toggle) {
                toggle.update_property([Gtk.AccessibleProperty.LABEL, Gtk.AccessibleProperty.DESCRIPTION], [row.title, row.detail]);
                line.activatable = true;
            }
            if (picked && toggle) {
                const mark = () => toggle.active ? line.add_css_class('chosen') : line.remove_css_class('chosen');
                toggle.connect('notify::active', mark);
                mark();
            }
            const list = new Gtk.ListBox({selection_mode: Gtk.SelectionMode.NONE, css_classes: ['panel']});
            if (toggle) list.connect('row-activated', () => { if (toggle.sensitive) toggle.activate(); });
            list.append(line);
            group.append(list);
        }
        if (!notes.length) return group;
        const box = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 8});
        box.append(group);
        for (const note of notes) box.append(new Gtk.Label({label: note, wrap: true, xalign: 0, css_classes: ['dim-label', 'caption']}));
        return box;
    }

    ask({title, body, yes}) {
        const dialog = new Adw.AlertDialog({heading: title, body});
        // Without a yes there is nothing to answer, only to read.
        dialog.add_response('no', yes ? pt ? 'Cancelar' : 'Cancel' : pt ? 'Fechar' : 'Close');
        if (yes) {
            dialog.add_response('yes', yes);
            dialog.set_response_appearance('yes', Adw.ResponseAppearance.DESTRUCTIVE);
        }
        dialog.close_response = dialog.default_response = 'no';
        dialog.connect('response', (_d, answer) => say('ask', answer));
        dialog.present(this.window);
    }

    /** Says nothing when the person gives up. */
    save({name, text}) {
        new Gtk.FileDialog({initial_name: name}).save(this.window, null, (dialog, chosen) => {
            let file;
            try { file = dialog.save_finish(chosen); } catch { return; }
            // What went wrong is in it: for this person only.
            const flags = Gio.FileCreateFlags.PRIVATE | Gio.FileCreateFlags.REPLACE_DESTINATION;
            file.replace_contents_bytes_async(new GLib.Bytes(new TextEncoder().encode(text)), null, false, flags, null, (_f, written) => {
                try { file.replace_contents_finish(written); say('saved.report', '1'); } catch { say('saved.report', '0'); }
            });
        });
    }
}

export function installStyle() {
    const style = new Gtk.CssProvider();
    style.load_from_file(Gio.File.new_for_uri(import.meta.url).get_parent().get_child('settings.css'));
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), style, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
}
