// Tests of the way back to the version before (`back.js`), with a stand-in for the notices of the shell and for the question about the
// password. Usage: gjs -m scripts/tests/linux-back.js
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

const here = Gio.File.new_for_uri(import.meta.url).get_parent().get_parent().get_parent();
const {WayBack} = await import(here.resolve_relative_path('Resources/linux/versailles@versailles.dev/back.js').get_uri());

const root = GLib.dir_make_tmp('versailles-back-XXXXXX');
const programs = `${root}/programs/`, kept = `${root}/kept/`;
for (const folder of [programs, kept]) GLib.mkdir_with_parents(folder, 0o700);
const write = (path, text) => GLib.file_set_contents(path, `${text}\n`);
const asks = `${root}/asks`;
/** What stands in for `pkexec`: it writes down what it was asked, and ends with that code. */
const answers = code => {
    write(asks, `#!/bin/sh\necho "$@" > ${root}/asked\nexit ${code}`);
    GLib.spawn_command_line_sync(`chmod 755 ${asks}`);
};

let shown = [];
const source = {addNotification: notice => shown.push(notice)};
const tray = {
    Urgency: {CRITICAL: 3}, getSystemSource: () => source,
    Notification: class {
        constructor(words) { Object.assign(this, words, {actions: []}); }
        addAction(label, act) { this.actions.push({label, act}); }
    },
};
let failed = 0;
const check = (what, isRight) => {
    print(`  ${isRight ? 'PASS' : 'FAIL'}: ${what}`);
    if (!isRight) failed = 1;
};
/** Openings that end, some of them after they were whole. */
const after = (loaded, openings) => {
    shown = [];
    const way = new WayBack(programs, loaded, tray, {kept, asks});
    for (const isWhole of openings) {
        way.began();
        if (isWhole) way.opened();
        way.left();
    }
    return shown.length;
};

write(`${programs}version.txt`, '1.0.1');
write(`${kept}previous`, '1.0.0');
check('two openings that fall say nothing', after('1.0.1', [false, false]) === 0);
check('the third one offers the version before', after('1.0.1', [false, false, false]) === 1);
check('by its number, and with one button', shown[0].body.includes('1.0.0') && shown[0].title.includes('1.0.1') && shown[0].actions.length === 1
    && shown[0].actions[0].label.includes('1.0.0'));
check('not at each opening after that', after('1.0.1', [false, false, false, false, false]) === 1);
check('one that opened starts the count over', after('1.0.1', [false, false, true, false, false]) === 0);
check('nor when the app is used and closed', after('1.0.1', [true, true, true, true]) === 0);
check('nor before the person logs in again', after('1.0.0', [false, false, false]) === 0);
check('nor in a copy that no package brought', after(undefined, [false, false, false]) === 0);
write(`${kept}previous`, 'x; rm');
check('nor with something else written there', after('1.0.1', [false, false, false]) === 0);
GLib.unlink(`${kept}previous`);
check('nor with nothing to go back to', after('1.0.1', [false, false, false]) === 0);

write(`${kept}previous`, '1.0.0');
const wait = ms => new Promise(done => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => (done(), GLib.SOURCE_REMOVE)));
for (const [code, notices, what] of [[0, 1, 'back: it asks for a login'], [126, 0, 'the person gave up: nothing is said'], [15, 1, 'it did not go: the page is told']]) {
    answers(code);
    after('1.0.1', [false, false, false]);
    const [notice] = shown.splice(0);
    GLib.unlink(`${root}/asked`);
    notice.actions[0].act();
    for (let i = 0; i < 100 && !GLib.file_test(`${root}/asked`, GLib.FileTest.EXISTS); i++) await wait(20);
    await wait(100);
    const asked = new TextDecoder().decode(GLib.file_get_contents(`${root}/asked`)[1]).trim();
    check(what, shown.length === notices && asked === `--disable-internal-agent ${programs}versailles-install back`);
}
GLib.spawn_command_line_sync(`rm -rf ${root}`);
System.exit(failed);
