// Local artwork for the guide. Only the illustration moves, never the real pointer.
import Adw from 'gi://Adw?version=1';
import Gtk from 'gi://Gtk?version=4.0';
import Pango from 'gi://Pango';
import PangoCairo from 'gi://PangoCairo';

const turn = 2 * Math.PI;
const stage = {width: 391, height: 348};
const graphite = 0x142449, ink = 0x151d26, white = 0xffffff;

function paint(cr, rgb, alpha = 1) {
    cr.setSourceRGBA((rgb >> 16) / 255, (rgb >> 8 & 255) / 255, (rgb & 255) / 255, alpha);
}

function tile(cr, x, y, width, height, radius, color, alpha = 1) {
    paint(cr, color, alpha);
    cr.newSubPath();
    cr.arc(x + width - radius, y + radius, radius, -turn / 4, 0);
    cr.arc(x + width - radius, y + height - radius, radius, 0, turn / 4);
    cr.arc(x + radius, y + height - radius, radius, turn / 4, turn / 2);
    cr.arc(x + radius, y + radius, radius, turn / 2, turn * .75);
    cr.closePath();
    cr.fill();
}

function text(cr, words, size, color, x, y) {
    const layout = PangoCairo.create_layout(cr);
    const face = Pango.FontDescription.from_string('Sans Medium');
    face.set_absolute_size(size * Pango.SCALE);
    layout.set_font_description(face);
    layout.set_text(words, -1);
    const [width, height] = layout.get_pixel_size();
    paint(cr, color);
    cr.moveTo(x - width / 2, y - height / 2);
    PangoCairo.show_layout(cr, layout);
}

function calendar(cr, day, part) {
    cr.save();
    cr.translate(-4, -18);
    cr.rotate(7 * turn / 360);
    for (let i = 3; i > 0; i--) tile(cr, -109 + i, -118 + 4 * i, 218, 237, 31, 0xc9d3db);
    tile(cr, -109, -118, 218, 237, 31, 0xf7fafc);
    tile(cr, -109, -118, 218, 62, 31, graphite);
    tile(cr, -109, -87, 218, 31, 0, graphite);
    text(cr, day, 21, white, 0, -87);
    text(cr, '19', 138, ink, 0, 27);
    if (part < 1) {
        cr.save();
        cr.translate(0, -56);
        cr.scale(1, 1 - part);
        tile(cr, -109, 0, 218, 175, 15, 0xf7fafc);
        text(cr, '18', 138, ink, 0, 83);
        cr.restore();
    }
    for (const x of [-61, 47]) {
        tile(cr, x, -131, 14, 36, 7, 0x96a8b4);
        tile(cr, x + 3, -131, 5, 34, 2, white, .85);
    }
    cr.restore();
    cr.save();
    cr.translate(98, 58);
    cr.rotate(turn / 40);
    tile(cr, -67, -67, 134, 134, 67, white);
    tile(cr, -65, -65, 130, 130, 65, 0xe4f1f4);
    for (let i = 0; i < 60; i++) {
        tile(cr, -1, -60, i % 5 ? 1 : 2, i % 5 ? 5 : 9, .5, ink, i % 5 ? .52 : 1);
        cr.rotate(turn / 60);
    }
    cr.rotate(turn * part);
    tile(cr, -2, -46, 4, 46, 2, ink);
    cr.rotate(turn * ((-80 + part * 20) / 360 - part));
    tile(cr, -2.5, -33, 5, 33, 2.5, ink);
    tile(cr, -5, -5, 10, 10, 5, 0xee3535);
    cr.restore();
}

function calculator(cr, success, part) {
    const keys = '789÷456×123−0,=+', sequence = [6, 7, 0, 14];
    const progress = part * sequence.length;
    const count = Math.floor(progress);
    cr.rotate(-turn / 72);
    tile(cr, -120, -157, 240, 314, 32, 0x202a34, success ? 1 : .53);
    text(cr, ['0', '6', '6 ×', '7', '42'][count], 50, white, 59, -103);
    for (let i = 0; i < keys.length; i++) {
        const x = -78 + i % 4 * 52, y = -41 + Math.floor(i / 4) * 52;
        const r = sequence[count] === i && progress - count > .8 ? 17 : 22;
        tile(cr, x - r, y - r, 2 * r, 2 * r, r, i % 4 === 3 ? 0xff9500 : white, i % 4 === 3 ? 1 : .16);
        text(cr, keys[i], 21, white, x, y);
    }
}

export function scene([kind, label, extra], appIcon) {
    const calendarPage = kind === 'calendar';
    const [day, request] = extra.split('\x1f');
    const art = new Gtk.DrawingArea({content_height: stage.height, hexpand: true, accessible_role: Gtk.AccessibleRole.IMG});
    const panel = new Gtk.Overlay({child: art});
    if (label) art.update_property([Gtk.AccessibleProperty.LABEL], [label]);
    if (kind === 'completion') {
        panel.add_overlay(new Gtk.Image({icon_name: appIcon, pixel_size: 165, css_classes: ['complete']}));
        return panel;
    }
    if (calendarPage) {
        panel.add_overlay(new Gtk.Label({label: request, wrap: true, halign: Gtk.Align.START, valign: Gtk.Align.END,
            margin_bottom: 16, css_classes: ['request']}));
    }
    const success = extra === '1';
    let part = calendarPage || success ? 1 : 0;
    art.set_draw_func((_area, cr, width, height) => {
        cr.translate(width / 2, height / 2);
        const scale = Math.min(1, width / stage.width);
        cr.scale(scale, scale);
        if (calendarPage) calendar(cr, day, part);
        else calculator(cr, success, part);
    });
    if (calendarPage || success) {
        const animation = new Adw.TimedAnimation({
            widget: art, value_from: 0, value_to: 1, duration: calendarPage ? 620 : 2272,
            easing: calendarPage ? Adw.Easing.EASE_IN_OUT_CUBIC : Adw.Easing.LINEAR,
            target: Adw.CallbackAnimationTarget.new(value => { part = value; art.queue_draw(); }),
        });
        art.connect('map', () => animation.play());
        art.connect('unmap', () => animation.skip());
    }
    return panel;
}
