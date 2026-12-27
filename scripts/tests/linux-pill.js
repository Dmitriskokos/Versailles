// Where the pill hangs, worked out without a desktop.
import {below} from '../../Resources/linux/versailles@versailles.dev/motion.js';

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
