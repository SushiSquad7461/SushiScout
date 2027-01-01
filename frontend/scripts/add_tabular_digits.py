#!/usr/bin/env python3
"""Adds tabular figures (the OpenType `tnum` feature) to Sushi Sans.

Sushi Sans has proportional digits only. Its "1" is less than half as wide as
its "0", so a running clock or a counter moves while it changes. Without this
feature, FontFeature.tabularFigures() does nothing in this font.

The script adds a copy of each digit, centered in one shared width. Text shows
the copies only if it asks for `tnum`. All other text does not change. The kern
table does not name the copies, so no kerning moves them.

Run it again if you replace the font file. It needs fontTools:
    pip install fonttools
    python frontend/scripts/add_tabular_digits.py
"""

import copy
from pathlib import Path

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.ttLib import TTFont

FONT = Path(__file__).resolve().parents[1] / "assets/fonts/SushiSans-Regular.ttf"


def main() -> None:
    font = TTFont(FONT, recalcTimestamp=False)
    if "GSUB" in font:
        features = font["GSUB"].table.FeatureList.FeatureRecord
        if any(record.FeatureTag == "tnum" for record in features):
            print("The font already has tnum. Nothing changed.")
            return
        # addOpenTypeFeaturesFromString replaces the whole table.
        raise SystemExit(
            "The font has a GSUB table without tnum. Nothing changed, "
            "because this script would replace that table."
        )

    cmap = font.getBestCmap()
    digits = [cmap[ord(digit)] for digit in "0123456789"]
    glyf, hmtx = font["glyf"], font["hmtx"]
    width = hmtx[cmap[ord("0")]][0]
    order = font.getGlyphOrder()

    for name in digits:
        glyph = copy.deepcopy(glyf[name])
        glyph.coordinates.translate(
            (round((width - (glyph.xMax - glyph.xMin)) / 2) - glyph.xMin, 0)
        )
        glyph.recalcBounds(glyf)
        copy_name = f"{name}.tf"
        order.append(copy_name)
        glyf.glyphs[copy_name] = glyph
        hmtx[copy_name] = (width, glyph.xMin)

    font.setGlyphOrder(order)
    glyf.setGlyphOrder(order)

    rules = "".join(f"sub {name} by {name}.tf;" for name in digits)
    addOpenTypeFeaturesFromString(font, f"feature tnum {{ {rules} }} tnum;")
    font.save(FONT)
    print(f"Added tnum. Each tabular digit is {width} units wide.")


if __name__ == "__main__":
    main()
