// A page with its keys still asks for no frame: counts the frames requested while nothing moves.
import Adw from 'gi://Adw?version=1';
import Gtk from 'gi://Gtk?version=4.0';
import GLib from 'gi://GLib';
import {keycaps} from '../../Resources/linux/settings-art.js';

Adw.init();
const sleep = ms => new Promise(resolve => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => { resolve(); return GLib.SOURCE_REMOVE; }));
const keys = keycaps(['Ctrl', 'Alt', 'Espaço'], false);
let requests = 0;
const queueDraw = keys.queue_draw.bind(keys), addTick = keys.add_tick_callback.bind(keys);
keys.queue_draw = () => { requests++; queueDraw(); };
keys.add_tick_callback = callback => { requests++; return addTick(callback); };
const win = new Gtk.Window({default_width: 800, default_height: 200, child: keys});
win.present();
const count = async ms => {
    requests = 0;
    await sleep(ms);
    return requests;
};
await sleep(2000);
const resting = await count(3000);
keys.setDown(0b011);
const pressing = await count(300);
await sleep(1000);
const held = await count(3000);
keys.setDown(0);
await sleep(1000);
const released = await count(3000);
print(`keycaps-idle: frames asked while still: resting=${resting} held=${held} released=${released} (while moving: ${pressing})`);
if (resting || held || released) throw new Error('the keys ask for frames while nothing moves');
if (!pressing) throw new Error('no frame was counted while a key moved: the counter proves nothing');
