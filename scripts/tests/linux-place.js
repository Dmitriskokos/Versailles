// The steps of `Place`, with a window of lies and no desktop: `gjs -m scripts/tests/linux-place.js`.
import {F11, place} from '../../Resources/linux/versailles@versailles.dev/place.js';

const check = (is, said) => { if (!is) throw new Error(said); };

/** A window that does what the shell does, and keeps what was done to it. `frame` is where it is; `restored` is the frame it
 *  returns to out of full screen or maximized, as the shell keeps it. `onMove` may refuse the size asked. */
function fakeWindow({frame = {x: 345, y: 153, width: 800, height: 600}, restored = null, full = false, flags = 0,
    movable = true, resizable = true, area = {x: 0, y: 32, width: 1920, height: 1048}, onMove = null} = {}) {
    const calls = [];
    const window = {
        calls, frame: {...frame}, full, flags, restored: restored ?? {...frame}, area,
        is_fullscreen: () => window.full,
        get_maximize_flags: () => window.flags,
        get_frame_rect: () => ({...window.frame}),
        unmake_fullscreen: () => { calls.push('unmake_fullscreen'); window.full = false; window.frame = {...window.restored}; },
        make_fullscreen: () => { calls.push('make_fullscreen'); window.full = true; },
        unmaximize: () => { calls.push('unmaximize'); window.flags = 0; window.frame = {...window.restored}; },
        set_maximize_flags: f => { calls.push(`set_maximize_flags:${f}`); window.flags = f; },
        allows_move: () => movable,
        allows_resize: () => resizable,
        get_work_area_current_monitor: () => window.area,
        move_resize_frame: (_user, x, y, width, height) => {
            calls.push(`move:${x},${y},${width},${height}`);
            if (onMove && !onMove(x, y, width, height)) return;
            window.frame = {x, y, width, height};
        },
    };
    return window;
}

// A clock that does not wait: each `now()` is 16 ms later, so the loop of 1 s takes 63 rounds.
function fakeClock() {
    let time = 0;
    return () => (time += 16);
}

const LEFT = [0, 0, 0.5, 1];

// 1. A browser in full screen leaves it with F11, not by the shell: Chrome taken out by the shell leaves its notice about Esc.
{
    const window = fakeWindow({full: true, restored: {x: 345, y: 153, width: 800, height: 600}});
    const pressed = [];
    const answer = await place(window, LEFT, {byKey: true, keys: symbols => pressed.push(...symbols), now: fakeClock()});
    check(answer === true, `A browser that goes there: ${answer}`);
    check(pressed.join() === String(F11), `F11 is pressed, not ${pressed}`);
    check(!window.calls.includes('unmake_fullscreen'), 'The shell does not take the browser out of full screen');
    check(window.frame.x === 0 && window.frame.width === 960, `It goes to the left half: ${JSON.stringify(window.frame)}`);
}

// 2. A window that will not move or be resized is put back as it was: full screen, and the frame from before it.
{
    const window = fakeWindow({full: true, movable: false, restored: {x: 345, y: 153, width: 800, height: 600}});
    const answer = await place(window, LEFT, {now: fakeClock()});
    check(answer === 'refused', `A window that will not move: ${answer}`);
    check(window.full, 'It is back in full screen');
    check(window.calls.includes('make_fullscreen'), 'Full screen is asked back');
    check(window.frame.x === 345 && window.frame.y === 153 && window.frame.width === 800,
        `Its old frame comes back, not (0,0): ${JSON.stringify(window.frame)}`);
}

// 3. A maximized window that does not fit goes back maximized, with the frame from before it was maximized.
{
    const window = fakeWindow({flags: 3, restored: {x: 345, y: 153, width: 800, height: 600}, onMove: () => false});
    const answer = await place(window, LEFT, {now: fakeClock()});
    check(answer === 'timeout', `A window that never takes the size: ${answer}`);
    check(window.flags === 3, `It is back maximized: ${window.flags}`);
    check(window.calls.includes('set_maximize_flags:3'), 'The flags are asked back');
    check(window.frame.x === 345 && window.frame.y === 153, `Its old frame comes back: ${JSON.stringify(window.frame)}`);
}

// 4. The person takes the window in the hand mid-move: the loop stops at once, nothing is put back and nothing more is done.
{
    const window = fakeWindow({onMove: () => false});
    let rounds = 0;
    const answer = await place(window, LEFT, {taken: () => ++rounds > 2, now: fakeClock()});
    check(answer === 'taken', `Taken by the person: ${answer}`);
    check(rounds <= 3, `It stops at once: ${rounds} rounds`);
    const moves = window.calls.filter(c => c.startsWith('move:'));
    check(moves.length <= 2, `No more moves after that: ${moves.length}`);
    check(!window.calls.some(c => c.includes('set_maximize') || c === 'make_fullscreen'), 'Nothing is put back');
}

// 5. A window that fits goes there, and the answer is `true`.
{
    const window = fakeWindow();
    const answer = await place(window, LEFT, {now: fakeClock()});
    check(answer === true, `It goes: ${answer}`);
    check(window.frame.x === 0 && window.frame.y === 32 && window.frame.width === 960 && window.frame.height === 1048,
        `On the left half of the work area: ${JSON.stringify(window.frame)}`);
}

// 6. A window that never gets there and never refuses says "timeout", and is put back where it was.
{
    const before = {x: 345, y: 153, width: 800, height: 600};
    const window = fakeWindow({frame: before, onMove: () => false});
    const answer = await place(window, LEFT, {now: fakeClock()});
    check(answer === 'timeout', `Out of time, not refused: ${answer}`);
    check(window.frame.x === before.x && window.frame.y === before.y && window.frame.width === before.width,
        `It is back where it was: ${JSON.stringify(window.frame)}`);
}

// 7. A place outside the screen is refused before anything is done.
{
    const window = fakeWindow();
    let threw = false;
    try { await place(window, [0.8, 0, 0.5, 1], {now: fakeClock()}); } catch { threw = true; }
    check(threw, 'A place that does not fit is refused');
    check(window.calls.length === 0, 'Nothing was done to the window');
}

// 8. One that has to be left alone is left as it is by then, before the first move or after it, and nothing is put back.
{
    const never = fakeWindow({flags: 3});
    check(await place(never, LEFT, {isLeft: () => true, now: fakeClock()}) === 'left' && never.calls.length === 0, `Left before anything: ${never.calls}`);
    const window = fakeWindow({onMove: () => false});
    let asked = 0;
    const answer = await place(window, LEFT, {isLeft: () => ++asked > 2, now: fakeClock()});
    check(answer === 'left', `Left on its way: ${answer}`);
    check(window.calls.length === 1, `Only the first move was made: ${window.calls}`);
}

print('linux-place: all 8 cases passed');
