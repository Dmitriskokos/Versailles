import Adw from 'gi://Adw?version=1';
import Gtk from 'gi://Gtk?version=4.0';
import {keycaps} from '../../Resources/linux/settings-art.js';

Adw.init();
let now = 1000;
const keys = keycaps(['Ctrl', 'Alt', 'Espaço'], false, () => now);
const expected = new Map([
    [0, 0], [12, .5075589935777383], [35, .9185817703825623], [90, 1],
    [130, .6947896886233454], [180, .07704956466774518], [270, -.0384337440407393], [390, -.00180904693286036],
]);
function check(condition, message) { if (!condition) throw new Error(message); }
function close(actual, wanted) { check(Math.abs(actual - wanted) < .00001, `${actual} != ${wanted}`); }

Gtk.Settings.get_default().gtk_enable_animations = true;
keys.setDown(1);
for (const ms of [0, 12, 35, 90]) {
    now = 1000 + ms / 1000;
    keys.advanceFrame();
    close(keys.motion[0].progress, expected.get(ms));
}
now = 1000.09;
keys.setDown(0);
for (const ms of [130, 180, 270, 390]) {
    now = 1000 + ms / 1000;
    keys.advanceFrame();
    close(keys.motion[0].progress, expected.get(ms));
}

Gtk.Settings.get_default().gtk_enable_animations = false;
keys.setDown(1);
check(keys.motion[0].progress === 1, 'Reduced motion changes colour without movement');
check(keys.motion[0].target === 1, 'Reduced motion still tracks the pressed key');
print('keycaps-motion: 8 frames and reduced motion passed');
