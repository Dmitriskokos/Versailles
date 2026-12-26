// The Settings window. The program says what each page has, in the lines of `SettingsPage.swift`, and hears what the person
// changes; nothing is decided here. It is a program of its own, there only while the window is open.
import Adw from 'gi://Adw?version=1';
import Gdk from 'gi://Gdk?version=4.0';
import Gio from 'gi://Gio';
import GioUnix from 'gi://GioUnix';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk?version=4.0';

const ICONS = {
    providers: 'network-server-symbolic', voice: 'audio-input-microphone-symbolic', shortcut: 'input-keyboard-symbolic',
    actions: 'input-mouse-symbolic', confirmations: 'security-high-symbolic', appearance: 'applications-graphics-symbolic',
    permissions: 'channel-secure-symbolic', privacy: 'preferences-system-privacy-symbolic', general: 'emblem-system-symbolic',
};
const TONES = {ok: 'success', bad: 'error', plain: 'dim-label'};
/** What a button without words draws: `SettingsLine.Icon` has the characters of the icon font of Windows. */
const DRAWINGS = {
    '\uE74A': 'go-up-symbolic', '\uE74B': 'go-down-symbolic', '\uE70F': 'document-edit-symbolic', '\uE74D': 'user-trash-symbolic', '\uE710': 'list-add-symbolic',
};
const SCENES = {calendar: 'x-office-calendar-symbolic', calculator: 'accessories-calculator-symbolic', completion: 'object-select-symbolic'};
/** These take the whole width, under the words of their row. */
const WIDE = new Set(['paragraph', 'preview', 'search', 'scene']);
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
            const [step, of, label, , title, body, detail] = fields;
            window.setup = {step: Number(step), of: Number(of), label, title, body, detail};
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
            const control = last = {kind, fields, items: []};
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
        control.set({valign: Gtk.Align.CENTER, width_request: Number(width)});
        control.selected = Math.max(0, items.findIndex(i => i.value === value));
        control.get_first_child().focus_on_click = false;
        control.connect('notify::selected', () => say(id, items[control.selected]?.value ?? ''));
        return control;
    },

    text([id, value, width, hint]) {
        const control = new Gtk.Entry({text: value, placeholder_text: hint, valign: Gtk.Align.CENTER, width_request: Math.max(200, Number(width))});
        sendWhenDone(control, id, value);
        return control;
    },

    secret([id, typed, hint]) {
        const control = new Gtk.PasswordEntry({placeholder_text: hint, show_peek_icon: true, valign: Gtk.Align.CENTER, width_request: 240});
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
        if (look === 'link') control.add_css_class('flat');
        control.connect('clicked', () => {
            // The field being typed in is said before the button that saves it.
            finishTyping();
            say(id);
        });
        return control;
    },

    recorder([id, title, recording]) {
        const control = new Gtk.ToggleButton({label: title, valign: Gtk.Align.CENTER});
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

    scene([kind, label, extra]) {
        const all = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 16, halign: Gtk.Align.CENTER, margin_top: 24, margin_bottom: 24});
        const drawing = new Gtk.Image({icon_name: SCENES[kind], pixel_size: 96, css_classes: ['accent']});
        if (label) drawing.update_property([Gtk.AccessibleProperty.LABEL], [label]);
        all.append(drawing);
        // The calendar says the day it moved to, and the request that moved it.
        if (kind === 'calendar') all.append(pill('dark', inLines(extra).split('\n').at(-1)));
        return all;
    },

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

class Settings {
    constructor(app) {
        this.stack = new Adw.ViewStack();
        const header = new Adw.HeaderBar();
        this.list = new Gtk.ListBox({selection_mode: Gtk.SelectionMode.SINGLE});
        this.list.add_css_class('navigation-sidebar');
        this.list.connect('row-selected', (_l, row) => { if (row) this.choose(row.versaillesPage); });
        const side = new Adw.ToolbarView({content: new Gtk.ScrolledWindow({child: this.list, hscrollbar_policy: Gtk.PolicyType.NEVER})});
        this.sideHeader = new Adw.HeaderBar();
        side.add_top_bar(this.sideHeader);
        const main = new Adw.ToolbarView({content: this.stack});
        main.add_top_bar(header);
        this.content = new Adw.NavigationPage({child: main, title: 'Versailles'});
        this.sidebar = new Adw.NavigationPage({child: side, title: 'Versailles'});
        this.split = new Adw.NavigationSplitView({content: this.content, sidebar: this.sidebar, min_sidebar_width: 200, max_sidebar_width: 240});
        this.steps = new Gtk.Stack({transition_duration: 180});
        this.footer = new Gtk.CenterBox({margin_top: 12, margin_bottom: 12, margin_start: 16, margin_end: 16});
        this.setup = new Adw.ToolbarView({content: this.steps, bottom_bar_style: Adw.ToolbarStyle.RAISED});
        this.setup.add_top_bar(new Adw.HeaderBar());
        this.setup.add_bottom_bar(this.footer);
        this.window = new Adw.ApplicationWindow({application: app, default_width: 860, default_height: 640, content: this.split, icon_name: 'dev.versailles.Versailles'});
        const narrow = new Adw.Breakpoint({condition: Adw.BreakpointCondition.parse('max-width: 620sp')});
        narrow.add_setter(this.split, 'collapsed', true);
        this.window.add_breakpoint(narrow);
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
        this.pages = [];
    }

    choose(id) {
        if (this.stack.visible_child_name && this.stack.visible_child_name !== id) say('window.section', id);
        this.stack.visible_child_name = id;
        this.content.title = this.pages.find(p => p.id === id)?.title ?? '';
        this.split.show_content = true;
    }

    show(description, section) {
        const told = read(description);
        this.window.title = told.title;
        if (told.setup) {
            this.showStep(told);
            return;
        }
        if (this.window.content !== this.split) this.window.content = this.split;
        this.pages = told.pages;
        const names = told.pages.map(p => p.id + p.title).join();
        if (names !== this.names) {
            this.names = names;
            this.list.remove_all();
            for (const page of told.pages) {
                const box = new Gtk.Box({spacing: 12, margin_top: 8, margin_bottom: 8, margin_start: 4, margin_end: 4});
                box.append(new Gtk.Image({icon_name: ICONS[page.id]}));
                box.append(new Gtk.Label({label: page.title, xalign: 0}));
                const row = new Gtk.ListBoxRow({child: box});
                row.versaillesPage = page.id;
                this.list.append(row);
            }
        }
        for (const page of told.pages) this.draw(page, this.stack);
        const now = section || this.stack.visible_child_name || told.pages[0]?.id;
        for (let row, i = 0; (row = this.list.get_row_at_index(i)); i++) if (row.versaillesPage === now) this.list.select_row(row);
        this.goTo(told.at);
    }

    /** One step of the setup takes the whole window. */
    showStep({setup, pages: [page], footer, at}) {
        const isNew = this.window.content !== this.setup;
        if (isNew) this.window.content = this.setup;
        this.draw(page, this.steps);
        const before = this.steps.visible_child_name;
        this.steps.set_visible_child_full(page.id, isNew || before === page.id ? Gtk.StackTransitionType.NONE : Gtk.StackTransitionType.CROSSFADE);
        const text = JSON.stringify(footer);
        if (text !== this.footerText) {
            this.footerText = text;
            this.drawFooter(footer);
        }
        this.goTo(at);
    }

    drawFooter(lines) {
        const [start, center, end] = [0, 0, 0].map(() => new Gtk.Box({spacing: 8, valign: Gtk.Align.CENTER}));
        const held = this.held;
        for (const {kind, fields} of lines) {
            if (kind === 'footer_button') {
                const [id, title, look, off, side] = fields;
                (side === 'left' ? start : end).append(this.control({kind: 'button', fields: [id, title, look, off]}));
            } else if (kind === 'footer_status') {
                center.append(this.control({kind: 'status', fields}));
            } else {
                const [text, ...keys] = fields;
                start.append(CONTROLS.keys(keys));
                start.append(new Gtk.Label({label: text, css_classes: ['dim-label']}));
            }
        }
        // Its text may be long: never against a button.
        center.set({margin_start: 16, margin_end: 16});
        this.footer.set({start_widget: start, center_widget: center, end_widget: end});
        if (held && this.controls.get(held.name)?.get_ancestor(Gtk.CenterBox)) this.controls.get(held.name).grab_focus();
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
        // What is being typed stays, and so does an open list: the program hears of it when the person is done.
        const isBusy = typing || this.window.focus_widget?.get_ancestor(Gtk.Popover);
        if (last && isBusy && stack.visible_child_name === page.id) {
            last.text = '';
            return;
        }
        const place = last?.widget.vadjustment.value ?? 0, held = this.held;
        const inside = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 24, margin_top: 12, margin_bottom: 24, margin_start: 16, margin_end: 16});
        if (page.story) inside.append(this.story(page.story));
        if (page.detail) inside.append(new Gtk.Label({label: page.detail, wrap: true, xalign: 0, css_classes: ['dim-label']}));
        for (const group of page.groups) inside.append(this.group(group));
        const widget = new Gtk.ScrolledWindow({child: new Adw.Clamp({child: inside, maximum_size: 640}), hscrollbar_policy: Gtk.PolicyType.NEVER});
        const visible = stack.visible_child_name;
        if (last) stack.remove(last.widget);
        stack.add_named(widget, page.id);
        if (visible && stack.get_child_by_name(visible)) stack.visible_child_name = visible;
        this.drawn.set(page.id, {text, widget});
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

    story({step, of, label, title, body, detail}) {
        const story = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 8});
        story.append(new Gtk.Label({label, xalign: 0, css_classes: ['caption-heading', 'dim-label']}));
        story.append(new Gtk.ProgressBar({fraction: step / of, margin_bottom: 12}));
        story.append(new Gtk.Label({label: title, wrap: true, xalign: 0, css_classes: ['title-1']}));
        story.append(new Gtk.Label({label: body, wrap: true, xalign: 0}));
        if (detail) story.append(new Gtk.Label({label: detail, wrap: true, xalign: 0, css_classes: ['dim-label']}));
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
        const group = new Adw.PreferencesGroup({title: GLib.markup_escape_text(title, -1)});
        if (extra.length) {
            const box = new Gtk.Box({spacing: 8});
            for (const control of extra.map(c => this.control(c)).filter(Boolean)) box.append(control);
            group.header_suffix = box;
        }
        const choices = new Map();
        for (const row of rows) {
            if (WIDE.has(row.kind)) {
                const control = this.control(row);
                group.add(new Adw.PreferencesRow({
                    activatable: false, focusable: false,
                    child: new Adw.Bin({child: control, margin_top: 12, margin_bottom: 12, margin_start: 12, margin_end: 12}),
                }));
                continue;
            }
            const line = new Adw.ActionRow({title: row.title, subtitle: row.detail, use_markup: false, title_lines: 0, subtitle_lines: 0});
            if (row.kind === 'option') {
                const check = new Gtk.CheckButton({active: row.on, valign: Gtk.Align.CENTER, group: choices.get(row.id) ?? null});
                if (!choices.has(row.id)) choices.set(row.id, check);
                check.connect('toggled', () => { if (check.active) say(row.id, row.value); });
                line.add_prefix(this.known(check, row.id + row.value));
                line.activatable_widget = check;
                for (const theme of {both: ['dark', 'light'], dark: ['dark'], light: ['light']}[row.sample] ?? []) line.add_suffix(pill(theme, row.word));
                if (row.badge) line.add_suffix(new Gtk.Label({label: row.badge, valign: Gtk.Align.CENTER, css_classes: ['dim-label', 'caption']}));
            }
            for (const control of row.controls.map(c => this.control(c)).filter(Boolean)) {
                // A button says what it does; the others are known by their row.
                if (row.title && !(control instanceof Gtk.Button)) control.update_property?.([Gtk.AccessibleProperty.LABEL], [row.title]);
                line.add_suffix(control);
                if (control instanceof Gtk.Switch) line.activatable_widget = control;
            }
            group.add(line);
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

const app = new Adw.Application({application_id: 'dev.versailles.Versailles', flags: Gio.ApplicationFlags.NON_UNIQUE});
app.connect('activate', () => {
    const style = new Gtk.CssProvider();
    style.load_from_string('.versailles-key { border: 1px solid alpha(currentColor, 0.25); border-bottom-width: 2px; border-radius: 6px; padding: 3px 8px; font-weight: 600; }'
        + ' .versailles-pill { border-radius: 999px; padding: 5px 14px; border: 1px solid alpha(currentColor, 0.2); }'
        + ' .versailles-pill.dark { background: #1c1c1e; color: white; } .versailles-pill.light { background: #f6f6f7; color: #1c1c1e; }'
        // Its last color, which it takes when full, is the one of a warning.
        + ' .versailles-level trough, .versailles-level block { min-height: 8px; } .versailles-level block.filled { background-color: @accent_bg_color; }');
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), style, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
    const settings = new Settings(app);
    const input = new Gio.DataInputStream({base_stream: new GioUnix.InputStream({fd: 0, close_fd: false})});
    const next = () => input.read_line_async(GLib.PRIORITY_DEFAULT, null, (_s, result) => {
        const [line] = input.read_line_finish_utf8(result);
        // The program ended, and its window with it.
        if (line === null) {
            app.quit();
            return;
        }
        const {open, section, update, ask, copy, save, level, close} = JSON.parse(line);
        if (open) {
            settings.show(open, section);
            settings.window.present();
        }
        if (update) settings.show(update);
        if (ask) settings.ask(ask);
        if (level !== undefined) settings.showLevel(level);
        if (copy !== undefined) settings.window.get_clipboard().set(copy);
        if (save) settings.save(save);
        if (close) settings.window.close();
        next();
    });
    next();
});
app.run([]);
