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

/** Draws one description again and says where each word is. */
function draw(description, page, height = 554) {
    settings.show(description, page);
    window.content.allocate(864, height, -1, null);
    words.splice(0, words.length, ...labels(window.content));
}
function* all(widget, type) {
    if (widget instanceof type) yield widget;
    for (let child = widget.get_first_child(); child; child = child.get_next_sibling()) yield* all(child, type);
}
const place = widget => widget.compute_bounds(window.content)[1];
const middle = box => box.get_y() + box.get_height() / 2;
function check(isRight, what) { if (!isRight) throw new Error(what); }

const close = 'footer_button\twindow.close\tClose\tmain\t\tright';
draw(`window\tExample\npage\tasking\tAsking\ngroup\tAsk before\nrow\tSend\tA message\nswitch\tsend\t1\t\tAsk before that\nrow\tHistory\tOf the browser\nswitch\thistory\t1\n${close}`, 'asking');
const [asked, plain] = [...all(window.content, Gtk.Switch)];
const word = bounds('Ask before that');
check(place(asked).get_x() > bounds('Send').get_x() && word.get_x() - place(asked).get_x() - place(asked).get_width() === 9, 'The word goes after its switch, 9 away, at the end of the row');
check(asked.get_ancestor(Gtk.ListBoxRow).has_css_class('chosen'), 'What is asked before is marked');
check(place(plain).get_x() < bounds('History').get_x() && !plain.get_ancestor(Gtk.ListBoxRow).has_css_class('chosen'), 'Other switches go before their words');
const button = [...all(window.content, Gtk.Button)].find(b => b.name === 'window.close'), end = place(button);
check(Math.abs(end.get_x() + end.get_width() - 822) < 1 && end.get_height() === 32, 'The button that closes stays 42 from the edge');

// The step of the setup has its story at the left, as wide as it says, whatever its rows have.
draw('window\tSetup\nsetup\t6\t7\tStep\t316\tLast\tDone.\nscene\tcalculator\tCalculator\t0\ngroup\tMore\nrow\tA switch with a long name\tAnd a longer explanation, which would take all of the width when nothing held it\nswitch\ta\t0\n'
    + 'footer_button\twelcome.back\tBack\t\t\tleft\nfooter_button\twelcome.next\tNext\tmain\t\tright');
const story = bounds('Last'), key = [...all(window.content, Gtk.Switch)][0], switchName = bounds('A switch with a long name');
check(place(key).get_x() === story.get_x() && switchName.get_x() + switchName.get_width() <= 48 + 316, 'The rows of the last test stay under the story');
const back = place([...all(window.content, Gtk.Button)].find(b => b.name === 'welcome.back'));
check(back.get_width() === 46 && back.get_height() === 46, 'The way back is round');
check(Math.abs(middle(place(key)) - middle(switchName)) <= 1, 'A switch is level with its name');
