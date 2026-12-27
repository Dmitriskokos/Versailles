// "Go back to the previous version", in the menu of the icon. A program of its own: it needs neither Versailles nor its extension,
// which may be what does not open. It looks for the copy, asks, and shows how it ended.
import Adw from 'gi://Adw?version=1';
import GLib from 'gi://GLib';
import {copyOf, gone, goBack, previous, read, says} from './back.js';

const programs = `${GLib.path_get_dirname(GLib.filename_from_uri(import.meta.url)[0])}/`;
const run = (...command) => {
    try { return GLib.spawn_sync(null, command, null, GLib.SpawnFlags.STDERR_TO_DEV_NULL, null); } catch { return [false, null, null, -1]; }
};

function find() {
    const [, said] = run('/usr/bin/dpkg-query', '-W', '-f', '${db:Status-Status}', 'versailles');
    const here = read(`${programs}version.txt`), isHalf = new TextDecoder().decode(said ?? new Uint8Array()) !== 'installed';
    const version = previous(here, isHalf);
    // Opened, and not only there: the password is for one that serves.
    return version && run('/usr/bin/dpkg-deb', '--contents', copyOf(version))[3] === 0 ? {here, version} : null;
}

const app = new Adw.Application({application_id: 'dev.versailles.Versailles.WayBack'});
const show = ([heading, body], action, act) => {
    const dialog = new Adw.AlertDialog({heading, body, close_response: 'close'});
    dialog.add_response('close', action ? says('Cancelar', 'Cancel') : says('Fechar', 'Close'));
    if (action) dialog.add_response('act', action);
    dialog.connect('response', (_dialog, chosen) => chosen === 'act' ? act() : app.quit());
    dialog.present(null);
};
app.connect('activate', () => {
    // Asked for twice, the window is there already.
    if (app.isAsking) return;
    app.isAsking = true;
    app.hold();
    const found = find();
    if (!found) return show(gone());
    show([says(`Voltar ao Versailles ${found.version}?`, `Go back to Versailles ${found.version}?`),
        says(`Ele fica no lugar do ${found.here}. As suas configurações continuam como estão. O sistema pede a sua senha.`,
            `It takes the place of ${found.here}. Your settings stay as they are. The system asks for your password.`)],
    says(`Voltar à ${found.version}`, `Go back to ${found.version}`), async () => show(await goBack(programs)));
});
app.run([]);
