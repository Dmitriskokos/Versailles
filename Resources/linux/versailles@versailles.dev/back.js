// The way back to the version before, for a new one that starts and falls before it is open. The program cannot offer it: it is not
// there. `versailles-install`, which the system runs after the person typed the password, does the exchange.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

// Where the installer keeps the version before, which only the administrator can write to.
const KEPT = '/var/lib/versailles/';
const OPENINGS = 3;

const read = path => {
    try { return new TextDecoder().decode(GLib.file_get_contents(path)[1]).trim(); } catch { return null; }
};
const says = (pt, en) => GLib.get_language_names()[0].startsWith('pt') ? pt : en;

/** @returns {?string} the version to go back to, when `loaded` is the one that is installed and there is another. */
export function before(loaded, programs, kept = KEPT) {
    // Of another package until the next login, the two may only not understand each other.
    if (!loaded || read(`${programs}version.txt`) !== loaded) return null;
    const version = read(`${kept}previous`);
    return /^\d+\.\d+\.\d+$/.test(version ?? '') && version !== loaded ? version : null;
}

export class WayBack {
    /**
     * @param {string} programs the folder of the package
     * @param {?string} loaded the version this extension came in
     * @param {object} tray where the shell shows its notices (`messageTray.js`)
     */
    constructor(programs, loaded, tray, {kept = KEPT, asks = '/usr/bin/pkexec'} = {}) {
        Object.assign(this, {_programs: programs, _loaded: loaded, _tray: tray, _kept: kept, _asks: asks, _openings: 0});
    }

    began() { this._openings++; }
    opened() { this._openings = 0; }

    /** The program ended. Said again only after as many more that did not open. */
    left() {
        if (this._openings < OPENINGS) return;
        this._openings = 0;
        const version = before(this._loaded, this._programs, this._kept);
        if (version) this._offer(version);
    }

    _offer(version) {
        const notice = this._say(says(`O Versailles ${this._loaded} não abre`, `Versailles ${this._loaded} does not open`),
            says(`A versão ${version} ainda está neste computador.`, `Version ${version} is still on this computer.`));
        notice.addAction(says(`Voltar à ${version}`, `Go back to ${version}`), () => this._goBack());
        this._tray.getSystemSource().addNotification(notice);
    }

    _say(title, body) {
        return new this._tray.Notification({source: this._tray.getSystemSource(), title, body, urgency: this._tray.Urgency.CRITICAL});
    }

    _goBack() {
        const end = went => {
            // The person closed the question about the password: nothing to say.
            if (went === 126) return;
            this._tray.getSystemSource().addNotification(went === 0
                ? this._say(says('A versão anterior do Versailles está de volta', 'The previous version of Versailles is back'),
                    says('Saia da sua conta e entre de novo para usar.', 'Log out and in again to use it.'))
                : this._say(says('Não deu para voltar à versão anterior', "Couldn't go back to the previous version"),
                    says('Baixe-a pela página do Versailles no GitHub.', "Download it from the page of Versailles on GitHub.")));
        };
        const launcher = new Gio.SubprocessLauncher({flags: Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE});
        // It refuses to run with a shell it does not know.
        launcher.unsetenv('SHELL');
        try {
            const process = launcher.spawnv([this._asks, '--disable-internal-agent', `${this._programs}versailles-install`, 'back']);
            process.wait_async(null, () => end(process.get_if_exited() ? process.get_exit_status() : -1));
        } catch {
            end(-1);
        }
    }
}
