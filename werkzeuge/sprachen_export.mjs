// Converts the language files of the browser game (referenz/lang-*.js) into JSON for Godot.
// Usage: node werkzeuge/sprachen_export.mjs
import fs from 'fs';
import path from 'path';
import { fileURLToPath, pathToFileURL } from 'url';
const hier = path.dirname(fileURLToPath(import.meta.url));
for (const l of ['de', 'en']) {
    const m = await import(pathToFileURL(path.join(hier, `../referenz/lang-${l}.js`)).href);
    fs.writeFileSync(path.join(hier, `../godot/daten/lang-${l}.json`), JSON.stringify(m.default, null, 1));
    console.log(l, Object.keys(m.default).length, 'Texte');
}
