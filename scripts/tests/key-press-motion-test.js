import assert from 'node:assert/strict';
import test from 'node:test';
import {advanceKey, keyPressAt, pressCurve} from '../../Resources/linux/key-press-motion.js';

const close = (actual, expected, tolerance = .002) => assert.ok(Math.abs(actual - expected) <= tolerance, `${actual} != ${expected}`);

test('the press follows the Mac curve and reaches the bottom at 90 ms', () => {
    close(pressCurve(0), 0);
    close(pressCurve(.012 / .09), .507559);
    close(pressCurve(.035 / .09), .918582);
    close(pressCurve(1), 1);
    close(keyPressAt({target: 1, from: 0}, .09), 1);
    close(keyPressAt({target: 1, from: 0}, 1), 1);
});

test('the release is the 250 ms, 0.72 damping spring and is back at 390 ms', () => {
    const key = {target: 0, from: 1, velocity: 0};
    close(keyPressAt(key, 0), 1);
    close(keyPressAt(key, .13), .014669);
    close(keyPressAt(key, .18), -.038411);
    close(keyPressAt(key, .27), -.007860);
    close(keyPressAt(key, .39), .001191);
});

test('a new press starts at the visible position and keeps its velocity', () => {
    const returning = {target: 0, from: 1, started: 0, velocity: 0};
    const at = advanceKey(returning, .18);
    assert.ok(at.progress < 0 && at.velocity < 0);
    const pressed = {target: 1, from: at.progress, started: .18, velocity: at.velocity};
    close(keyPressAt(pressed, 0), at.progress);
    close(keyPressAt(pressed, .09), 1);
});

test('a short release still finishes the 90 ms press', () => {
    const key = {target: 1, from: 0, started: 0, velocity: 0};
    assert.deepEqual(advanceKey(key, 0), {progress: 0, velocity: 0});
    close(advanceKey(key, .01).progress, keyPressAt(key, .01));
    assert.deepEqual(advanceKey(key, .09), {progress: 1, velocity: 0});
});
