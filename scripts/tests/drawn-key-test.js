// Which drawn key a keyboard key lights, for the keys the page shows. Needs a display, as the page does.
import Gdk from 'gi://Gdk?version=4.0';
import Gtk from 'gi://Gtk?version=4.0';
import {drawnKey} from '../../Resources/linux/settings-view.js';

Gtk.init();
const names = ['Ctrl', 'Alt', 'Super', 'Espaço'];
const cases = [
    ['Control_L', {name: 'Ctrl', source: 'left'}],
    ['Control_R', {name: 'Ctrl', source: 'right'}],
    ['Alt_L', {name: 'Alt', source: 'left'}],
    ['Alt_R', {name: 'Alt', source: 'right'}],
    // The right Alt of ABNT2 and of every layout with level3(ralt_switch) is AltGr.
    ['ISO_Level3_Shift', {name: 'Alt', source: 'right'}],
    ['Super_L', {name: 'Super', source: 'left'}],
    ['Super_R', {name: 'Super', source: 'right'}],
    ['space', {name: 'Espaço', source: 'keyboard'}],
];
for (const [keyname, wanted] of cases) {
    const got = drawnKey(names, Gdk.keyval_from_name(keyname));
    if (JSON.stringify(got) !== JSON.stringify(wanted)) throw new Error(`${keyname}: ${JSON.stringify(got)} != ${JSON.stringify(wanted)}`);
}
if (drawnKey(['Ctrl'], Gdk.keyval_from_name('ISO_Level3_Shift')) !== null) throw new Error('AltGr lit a key the shortcut does not have');
print(`drawn-key: ${cases.length + 1} cases passed`);
