#!/usr/bin/env python3
"""Build Strand/Resources/usda-foods.deflate from USDA FoodData Central (public domain).

Download the SR Legacy and Foundation Foods JSON from https://fdc.nal.usda.gov/download-datasets,
unzip them, then:  python3 Tools/build-usda-foods.py <sr_legacy.json> <foundation.json>
The table is TSV (see FoodDatabase.parse), raw-deflated so iOS reads it with NSData.decompressed(.zlib).
"""
import json, re, sys, zlib

SKIP = {"Baby Foods", "American Indian/Alaska Native Foods"}
COLS = [("208", "energy"), ("203", "protein"), ("205", "carbs"), ("204", "fat"), ("291", "fiber"), ("269", "sugar"),
        ("606", "saturatedFat"), ("645", "monoFat"), ("646", "polyFat"), ("605", "transFat"), ("601", "cholesterol"),
        ("307", "sodium"), ("306", "potassium"), ("301", "calcium"), ("303", "iron"), ("304", "magnesium"), ("309", "zinc"),
        ("305", "phosphorus"), ("401", "vitaminC"), ("320", "vitaminA"), ("328", "vitaminD"), ("418", "vitaminB12"),
        ("415", "vitaminB6"), ("435", "folate"), ("404", "thiamin"), ("405", "riboflavin"), ("406", "niacin"),
        ("323", "vitaminE"), ("430", "vitaminK"), ("317", "selenium"), ("262", "caffeine"), ("221", "alcohol"), ("255", "water")]


def main(sr_path, fnd_path, out="Strand/Resources/usda-foods.deflate"):
    sr = json.load(open(sr_path))["SRLegacyFoods"]
    fnd = json.load(open(fnd_path))
    fnd = fnd[list(fnd)[0]]
    cats, rows, seen = {}, [], set()
    for f in fnd + sr:
        cat = (f.get("foodCategory") or {}).get("description", "Other")
        if cat in SKIP:
            continue
        name = re.sub(r"\s*\(Includes foods for USDA's Food Distribution Program\)", "", f["description"])
        name = name.replace("\xa0", " ").replace("\t", " ").strip()
        if name.lower() in seen:
            continue
        vals = {}
        for n in f.get("foodNutrients", []):
            num, amount = n.get("nutrient", {}).get("number"), n.get("amount")
            if num and amount is not None:
                vals.setdefault(num, amount)
        vals.setdefault("208", vals.get("957", vals.get("958")))
        if vals["208"] is None:
            continue
        seen.add(name.lower())
        cats.setdefault(cat, len(cats))
        nums = ["" if vals.get(k) is None else "%g" % round(vals[k], 3) for k, _ in COLS]
        portions = []
        for p in f.get("foodPortions", [])[:5]:
            grams = p.get("gramWeight")
            if not grams:
                continue
            unit = ((p.get("measureUnit") or {}).get("name") or "").strip()
            unit = "" if unit == "undetermined" else unit
            label = " ".join(x for x in ["%g" % (p.get("amount") or 1), unit, (p.get("modifier") or "").strip()] if x)
            portions.append("%s=%g" % (re.sub(r"\s+", " ", label).replace("|", "/"), round(grams, 1)))
        rows.append("\t".join([str(f["fdcId"]), name, str(cats[cat])] + nums + ["|".join(portions)]))
    rows += cafe_drinks(rows, cats)
    head = ["\t".join(["#cats"] + sorted(cats, key=cats.get)), "\t".join(["#cols"] + [k for _, k in COLS])]
    text = "\n".join(head + rows) + "\n"
    co = zlib.compressobj(9, zlib.DEFLATED, -15)
    open(out, "wb").write(co.compress(text.encode()) + co.flush())
    print(len(rows), "foods")


# Café drinks USDA does not list, made from USDA's own espresso and milk in usual café proportions
# (millilitres of espresso, of milk, which milk). Milk weighs ~1.03 g per ml; espresso ~1.0.
CAFE = [
    ("Latte (2% milk)", 60, 295, "Milk, reduced fat, fluid, 2% milkfat, with added vitamin A and vitamin D", "1 grande (355 ml)"),
    ("Latte (oat milk)", 60, 295, "Oat milk, unsweetened, plain, refrigerated", "1 grande (355 ml)"),
    ("Cappuccino (2% milk)", 60, 180, "Milk, reduced fat, fluid, 2% milkfat, with added vitamin A and vitamin D", "1 grande (355 ml)"),
    ("Flat white (whole milk)", 60, 230, "Milk, whole, 3.25% milkfat, with added vitamin D", "1 grande (355 ml)"),
]
ESPRESSO = "Beverages, coffee, brewed, espresso, restaurant-prepared"


def cafe_drinks(rows, cats):
    by_name = {r.split("\t")[1]: r.split("\t") for r in rows}
    if ESPRESSO not in by_name:
        return []
    cat = str(cats.setdefault("Beverages", len(cats)))
    out = []
    for i, (name, esp_ml, milk_ml, milk, portion) in enumerate(CAFE):
        if milk not in by_name:
            continue
        e, m = by_name[ESPRESSO], by_name[milk]
        grams = esp_ml + milk_ml * 1.03
        nums = []
        for k in range(len(COLS)):
            ev, mv = e[3 + k], m[3 + k]
            if ev == "" and mv == "":
                nums.append("")
                continue
            total = (float(ev or 0) * esp_ml + float(mv or 0) * milk_ml * 1.03) / 100
            nums.append("%g" % round(total / grams * 100, 3))
        out.append("\t".join([str(9_900_000 + i), name, cat] + nums + ["%s=%g" % (portion, round(grams, 1))]))
    return out


if __name__ == "__main__":
    main(*sys.argv[1:3])
