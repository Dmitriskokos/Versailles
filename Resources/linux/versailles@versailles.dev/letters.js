// The letters of what is drawn here: those of the Settings window, matched with the Mac, whatever face the desktop has.
import PangoCairo from 'gi://PangoCairo';

// Read once: turning the extension off and on finds it here.
let faces;

/**
 * Gives `actor`, and all that is ever put in it, the face in `file`; `stylesheet.css` asks for it by name. The shell has its own list of
 * faces for all it draws, and this one never enters it: there, it would also answer whoever asks GNOME for a face that is missing.
 */
export function dress(actor, file) {
    if (!faces) {
        const all = PangoCairo.FontMap.new();
        try { all.add_font_file(file); } catch (e) {
            console.warn(`Versailles: the letters did not open: ${e.message}`);
            return;
        }
        faces = all;
    }
    actor.get_pango_context().set_font_map(faces);
    actor.connect('child-added', (_a, child) => dress(child, file));
    for (const child of actor.get_children()) dress(child, file);
}
