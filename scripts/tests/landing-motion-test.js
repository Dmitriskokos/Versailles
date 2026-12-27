import assert from 'node:assert/strict';
import test from 'node:test';
import {landingAt} from '../../Resources/linux/key-press-motion.js';

test('a key lands from rest, overshoots a little and is at rest after 1.5 s', () => {
    assert.equal(landingAt(0), 0);
    assert.equal(landingAt(-1), 0);
    assert.ok(Math.abs(landingAt(1.5) - 1) < 1e-6, `${landingAt(1.5)}`);
    const peak = Math.max(...Array.from({length: 300}, (_, i) => landingAt(i * .005)));
    assert.ok(peak > 1 && peak < 1.05, `overshoot ${peak}`);
});
