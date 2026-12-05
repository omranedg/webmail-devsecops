#!/usr/bin/env python3
"""Génère assets/palette.css : les règles de couleur de la skin Elastic réécrites dans la palette du projet.

Elastic fixe ses couleurs en dur dans une feuille de style compilée. Plutôt que de modifier la skin
(elle est remplacée à chaque mise à jour de Roundcube) ou d'écrire cent sélecteurs à la main, ce script
lit la feuille officielle et n'en garde que les déclarations qui contiennent une couleur de la famille
« ardoise bleu-vert » ou « cyan » d'Elastic, réécrites vers une teinte indigo. Chargé après la skin par le
plugin, le résultat la recolore partout (clair, sombre, états survolés et sélectionnés) sans toucher à la
mise en page : seules les déclarations de couleur sont reprises.

    python3 build_palette.py --css styles.min.css --out ../assets/palette.css
Source : <racine>/static.php/skins/elastic/styles/styles.min.css d'une instance Roundcube 1.7.x.
"""
import argparse
import colorsys
import re
import sys

SLATE_HUE = 226 / 360   # teinte cible des gris (bleu nuit)
ACCENT_HUE = 233 / 360  # teinte cible de l'accent (indigo)

HEX = re.compile(r"#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b")
RGB = re.compile(r"rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*(?:,\s*([0-9.]+)\s*)?\)")


def shift(r: int, g: int, b: int):
    """Renvoie la couleur recolorée, ou None si elle n'appartient pas aux familles visées."""
    h, l, s = colorsys.rgb_to_hls(r / 255, g / 255, b / 255)
    hue = h * 360
    if 170 <= hue <= 215 and s >= 0.6 and 0.25 <= l <= 0.85:  # accent cyan d'Elastic
        h2, l2, s2 = ACCENT_HUE, min(0.97, l + 0.01), min(1.0, s * 0.78)
    elif 165 <= hue <= 215 and s <= 0.30:  # gris ardoise bleu-vert (fonds, bordures, textes)
        h2, l2, s2 = SLATE_HUE, l, min(0.45, s * 1.5 + 0.03)
    else:
        return None
    r2, g2, b2 = colorsys.hls_to_rgb(h2, l2, s2)
    return round(r2 * 255), round(g2 * 255), round(b2 * 255)


def sub_hex(m: re.Match):
    raw = m.group(0)[1:]
    if len(raw) == 3:
        raw = "".join(c * 2 for c in raw)
    r, g, b = int(raw[0:2], 16), int(raw[2:4], 16), int(raw[4:6], 16)
    out = shift(r, g, b)
    if out is None:
        return m.group(0)
    return "#%02x%02x%02x%s" % (*out, raw[6:8])


def sub_rgb(m: re.Match):
    r, g, b = int(m.group(1)), int(m.group(2)), int(m.group(3))
    out = shift(r, g, b)
    if out is None:
        return m.group(0)
    a = m.group(4)
    return "rgba(%d,%d,%d,%s)" % (*out, a) if a is not None else "rgb(%d,%d,%d)" % out


def recolor(value: str) -> str:
    return RGB.sub(sub_rgb, HEX.sub(sub_hex, value))


def split_top(text: str, sep: str):
    """Découpe sur `sep` hors parenthèses et guillemets (url(data:…;base64,…) contient des « ; »)."""
    parts, depth, quote, cur = [], 0, "", []
    for ch in text:
        if quote:
            cur.append(ch)
            if ch == quote:
                quote = ""
            continue
        if ch in "\"'":
            quote = ch
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif ch == sep and depth == 0:
            parts.append("".join(cur))
            cur = []
            continue
        cur.append(ch)
    parts.append("".join(cur))
    return parts


def blocks(css: str):
    """Itère les blocs de premier niveau : (prélude, corps) ; le corps est le texte entre accolades."""
    i, n = 0, len(css)
    while i < n:
        j = css.find("{", i)
        if j < 0:
            return
        depth, k = 1, j + 1
        while k < n and depth:
            depth += {"{": 1, "}": -1}.get(css[k], 0)
            k += 1
        yield css[i:j].strip(), css[j + 1:k - 1]
        i = k


def process(css: str):
    for prelude, body in blocks(css):
        if prelude.startswith("@media") or prelude.startswith("@supports"):
            inner = "".join(process(body))
            if inner:
                yield f"{prelude}{{{inner}}}"
        elif prelude.startswith("@keyframes") or prelude.startswith("@font-face") or prelude.startswith("@"):
            continue
        else:
            kept = []
            for decl in split_top(body, ";"):
                if ":" not in decl or "url(" in decl:
                    continue
                new = recolor(decl)
                if new != decl:
                    kept.append(new.strip())
            if kept:
                yield f"{prelude}{{{';'.join(kept)}}}"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--css", required=True, help="styles.min.css d'Elastic")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    src = re.sub(r"/\*.*?\*/", "", open(args.css, encoding="utf-8").read(), flags=re.S)
    rules = list(process(src))
    header = ("/* Généré par tools/build_palette.py à partir de la feuille Elastic de Roundcube 1.7.x : ne pas modifier à la main.\n"
              "   Recolore la skin (ardoise bleu-vert → bleu nuit, cyan → indigo) en ne reprenant que les couleurs. */\n")
    open(args.out, "w", encoding="utf-8").write(header + "\n".join(rules) + "\n")
    print(f"{len(rules)} règles recolorées, {sum(len(r) for r in rules) // 1024} Ko", file=sys.stderr)


if __name__ == "__main__":
    main()
