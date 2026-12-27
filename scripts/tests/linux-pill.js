// Where the pill hangs, how its corners turn and how much room the bar has for words, worked out without a desktop.
import Gio from 'gi://Gio';
import {smooth} from '../../Resources/linux/versailles@versailles.dev/look.js';
import {FIELD, below} from '../../Resources/linux/versailles@versailles.dev/motion.js';

const check = (is, said) => { if (!is) throw new Error(said); };
// A screen of 1280 under a panel of 32, with the notice of GNOME in the middle of it.
const notice = {left: 390, top: 32, width: 500, height: 110}, at = change => below({...notice, ...change}, 640, 32);
check(32 + 36 + at({}) === 32 + 110 + 12, 'The pill hangs right under the notice');
check(at({height: 180}) === at({}) + 70, 'It goes lower for a notice that opens');
check(at({height: 0}) === 0, 'It stays where it was with no notice');
check(at({height: 10}) === 0, 'It never goes up');
check(at({left: 970, width: 300}) === 0, 'A notice beside it is left alone');
check(at({left: 900, width: 370}) > 0, 'One that reaches it is not');
check(at({top: 1112}) === 0 && at({top: -900}) === 0, 'Nor is one on another screen in the way');

// The corners of the bar turn as those of the Mac: from further away than an arc, and through nearly the same middle.
const drawn = (width, height, radius) => {
    const points = [], put = (...all) => points.push(all.slice(-2)), arcs = [];
    smooth({newPath() {}, closePath() {}, moveTo: put, lineTo: put, curveTo: put, arc: (...all) => arcs.push(all)}, 0, 0, width, height, radius);
    return {points, arcs};
};
const bar = drawn(420, 116, 28);
check(!bar.arcs.length && bar.points.every(([x, y]) => x >= 0 && x <= 420 && y >= 0 && y <= 116), 'The path stays in its surface');
check([[420 - 42.8, 0], [420, 42.8], [420, 116 - 42.8], [420 - 42.8, 116], [42.8, 116], [0, 116 - 42.8], [0, 42.8], [42.8, 0]]
    .every(([x, y]) => bar.points.some(([a, b]) => Math.hypot(a - x, b - y) < 0.1)), 'It leaves each side where the Mac does');
check(bar.points.slice(0, -1).every(([x, y], i) => Math.hypot(bar.points[i + 1][0] - x, bar.points[i + 1][1] - y) < 420 - 85), 'It goes round without crossing itself');
check(drawn(350, 56, 28).arcs.length === 4, 'The pill has no room for them, and is two half circles');

// The Mac's editor is 368 wide, and leaves 2 at each side of the words (`lineFragmentPadding`).
const [, style] = Gio.File.new_for_uri(import.meta.url).resolve_relative_path('../../../Resources/linux/versailles@versailles.dev/stylesheet.css').load_contents(null);
const side = Number(new TextDecoder().decode(style).match(/^\.versailles-entry[^{]*\{[^}]*padding: \d+px (\d+)px/m)[1]);
check(FIELD.width - 2 - 2 * side === 368 - 2 * 2, 'Long words go on in the next line where they do on the Mac');
