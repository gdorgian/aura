#!/usr/bin/env python3
"""Build Strand/Resources/dish-foods.deflate from Tools/dish-values.json (written by extract-dish-values.py).

    python3 Tools/build-dish-foods.py

Every dish carries a published per-100 g value for that dish (USDA FNDDS, UK CoFID or ANSES-CIQUAL) and its source.
Same table shape as usda-foods.deflate (see FoodDatabase.parse), plus a last column of own-language names
("el=Μουσακάς") that search reads and the app shows in that language. Standard library only.
"""
import json, zlib

USDA = "Strand/Resources/usda-foods.deflate"


def stable_id(source):
    """A dish's id from its source citation (FNV-1a), so a saved food keeps pointing at the same dish when the list
    changes order. Kept in 8,000,000-8,999,999, clear of the USDA ids."""
    h = 0x811C9DC5
    for byte in source.encode():
        h = ((h ^ byte) * 0x01000193) & 0xFFFFFFFF
    return 8_000_000 + h % 1_000_000


def main(values="Tools/dish-values.json", out="Strand/Resources/dish-foods.deflate"):
    cols = zlib.decompress(open(USDA, "rb").read(), -15).decode().splitlines()[1].split("\t")[1:]
    dishes = json.load(open(values))["dishes"]
    cats, rows = {}, []
    for d in dishes:
        cat = d["cuisine"] + " dishes"
        cats.setdefault(cat, len(cats))
        nums = ["" if d["per100g"].get(c) is None else "%g" % round(d["per100g"][c], 3) for c in cols]
        portions = "|".join(f"{label}={grams:g}" for label, grams in d["portions"])
        aliases = "|".join(f"{lang}={d[lang]}" for lang in ("el", "ka") if d.get(lang))
        rows.append("\t".join([str(stable_id(d["source"])), d["en"], str(cats[cat])] + nums + [portions, aliases]))
    ids = [r.split("\t")[0] for r in rows]
    assert len(set(ids)) == len(ids), "two dishes hash to one id; change one dish's source text"
    head = ["\t".join(["#cats"] + sorted(cats, key=cats.get)), "\t".join(["#cols"] + cols)]
    text = "\n".join(head + rows) + "\n"
    co = zlib.compressobj(9, zlib.DEFLATED, -15)
    open(out, "wb").write(co.compress(text.encode()) + co.flush())
    print(len(rows), "dishes")


if __name__ == "__main__":
    main()
