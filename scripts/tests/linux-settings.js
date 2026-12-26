// Measure the real controls without presenting a window or starting the assistant.
import Adw from 'gi://Adw?version=1';
import Gtk from 'gi://Gtk?version=4.0';
import {Settings, installStyle} from '../../Resources/linux/settings-view.js';

Adw.init();
installStyle();
const settings = new Settings(null);
const pages = 'window\tExample\npage\tvoice\tVoice\ngroup\tOne\nrow\tLocal\npage\tgeneral\tGeneral\ngroup\tTwo\nrow\tVersion';
settings.show(pages, 'general');
const {window} = settings;
window.content.allocate(864, 554, -1, null);
function* labels(widget) {
    if (widget instanceof Gtk.Label) yield widget;
    for (let child = widget.get_first_child(); child; child = child.get_next_sibling()) yield* labels(child);
}
const words = [...labels(window.content)];
function bounds(text) {
    const label = words.find(w => w.label === text && w.get_width());
    if (!label) throw new Error(text);
    return label.compute_bounds(window.content)[1];
}
const voice = bounds('Voice'), general = bounds('General'), version = bounds('Version');
if (voice.get_y() !== general.get_y() || voice.get_x() >= general.get_x() || general.get_y() >= version.get_y())
    throw new Error('Both sections must sit side by side above the selected page');
