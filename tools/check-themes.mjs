// Vérifie les thèmes de la galerie : themes/*.explorateurtheme (gratuits) et themes/paid/*.json (vendus par leur auteur).
// Utilisation : node tools/check-themes.mjs     Le site s'en sert aussi pour produire sa galerie.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { pathToFileURL } from "node:url";

const DIR = new URL("../themes/", import.meta.url);
const HEX = /^#[0-9A-Fa-f]{6}$/;
const BUTTONS = ["back", "forward", "up", "refresh", "new", "cut", "copy", "paste", "rename", "share", "delete"];
const RESERVED = ["system", "aurora", "sand"];

export function checkTheme(t, expectedId, paid = false) {
  const e = [];
  const text = (v, k, max = 40) => { if (typeof v !== "string" || !v.trim() || v.length > max || /[\p{Cc}<>]/u.test(v)) e.push(k); };
  const oneOf = (v, k, list) => { if (v !== undefined && !list.includes(v)) e.push(k); };
  if (t?.format !== 1) return ["format"];
  if (!/^[a-z0-9][a-z0-9-]{1,47}$/.test(t.id) || RESERVED.includes(t.id) || t.id !== expectedId) e.push("id (= nom du fichier)");
  text(t.name, "name");
  text(t.author, "author");
  if (!["light", "dark"].includes(t.appearance)) e.push("appearance");
  for (const k of ["chrome", "sidebar", "content", "field", "accent"]) if (!HEX.test(t.colors?.[k])) e.push("colors." + k);
  oneOf(t.layout, "layout", ["classic", "mirrored", "fullSidebar"]);
  oneOf(t.symbolWeight, "symbolWeight", ["light", "regular", "semibold"]);
  if (t.icons !== undefined) {
    if (!["system", "outline", "paper"].includes(t.icons?.style)) e.push("icons.style");
    for (const k of ["folder", "folder2"]) if (t.icons?.[k] !== undefined && !HEX.test(t.icons[k])) e.push("icons." + k);
  }
  for (const [k, v] of Object.entries(t.symbols ?? {})) if (!BUTTONS.includes(k) || !/^[a-z0-9.]{1,80}$/.test(v)) e.push("symbols." + k);
  const known = ["format", "id", "name", "author", "appearance", "colors", "layout", "icons", "symbolWeight", "symbols", ...(paid ? ["price", "buy"] : [])];
  for (const k of Object.keys(t)) if (!known.includes(k)) e.push("champ inconnu : " + k);
  if (paid) {
    text(t.price, "price", 20);
    try { const u = new URL(t.buy); if (u.protocol !== "https:" || u.username || /["'<>\s]/.test(t.buy)) e.push("buy (https)"); } catch { e.push("buy"); }
  }
  return e;
}

export function loadThemes() {
  const errors = [], themes = [], seen = new Set();
  for (const [dir, ext, paid] of [["", ".explorateurtheme", false], ["paid/", ".json", true]]) {
    for (const f of readdirSync(new URL(dir, DIR)).sort()) {
      if (!f.endsWith(ext)) continue;
      const url = new URL(dir + encodeURIComponent(f), DIR), id = f.slice(0, -ext.length);
      try {
        if (statSync(url).size > 65536) throw new Error("plus de 64 Ko");
        const theme = JSON.parse(readFileSync(url, "utf8"));
        const e = checkTheme(theme, id, paid);
        if (seen.has(id)) e.push("identifiant déjà pris");
        seen.add(id);
        if (e.length) errors.push(`${dir}${f} : ${e.join(", ")}`); else themes.push({ ...theme, paid });
      } catch (err) { errors.push(`${dir}${f} : ${err.message}`); }
    }
  }
  return { themes, errors };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const { themes, errors } = loadThemes();
  if (errors.length) { console.error("Thèmes à corriger :\n  " + errors.join("\n  ")); process.exit(1); }
  console.log(`✓ ${themes.length} thèmes valides`);
}
