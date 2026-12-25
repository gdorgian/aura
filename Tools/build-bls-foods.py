#!/usr/bin/env python3
"""Build Strand/Resources/bls-foods.deflate from the German Nutrient Database BLS 4.0.

Data: Max Rubner-Institut (2025): Bundeslebensmittelschlüssel (BLS), Version 4.0, Deutsche Nährstoffdatenbank.
Karlsruhe. DOI 10.25826/Data20251217-134202-0. Licence CC BY 4.0 (https://blsdb.de, "Download BLS-Daten").

Download BLS_4_0_2025_DE.zip from https://blsdb.de, unzip it, then:
    python3 Tools/build-bls-foods.py <BLS_4_0_Daten_2025_DE.xlsx>
The table has the same shape as usda-foods.deflate (see FoodDatabase.parse): English names, nutrients per 100 g
in Aura's units, no portions (BLS lists none). Python standard library only.
"""
import re, sys, zipfile, zlib
import xml.etree.ElementTree as ET

M = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"

# Aura nutrient: (BLS column tags summed, factor to Aura's unit). Carbohydrate is TOTAL (available + fibre),
# the meaning of the USDA table's carbohydrate by difference, so both built-in tables mean the same thing.
COLS = [("energy", ["ENERCC"], 1), ("protein", ["PROT625"], 1), ("carbs", ["CHO", "FIBT"], 1), ("fat", ["FAT"], 1),
        ("fiber", ["FIBT"], 1), ("sugar", ["SUGAR"], 1), ("saturatedFat", ["FASAT"], 1), ("monoFat", ["FAMS"], 1),
        ("polyFat", ["FAPU"], 1), ("cholesterol", ["CHORL"], 1), ("sodium", ["NA"], 1), ("potassium", ["K"], 1),
        ("calcium", ["CA"], 1), ("iron", ["FE"], 1), ("magnesium", ["MG"], 1), ("zinc", ["ZN"], 1),
        ("phosphorus", ["P"], 1), ("chloride", ["CLD"], 1), ("copper", ["CU"], 0.001), ("manganese", ["MN"], 0.001),
        ("iodine", ["ID"], 1), ("chromium", ["CR"], 1), ("molybdenum", ["MO"], 1), ("vitaminA", ["VITAA"], 1),
        ("vitaminC", ["VITC"], 1), ("vitaminD", ["VITD"], 1), ("vitaminE", ["VITE"], 1), ("vitaminK", ["VITK"], 1),
        ("thiamin", ["THIA"], 1), ("riboflavin", ["RIBF"], 1), ("niacin", ["NIA"], 1),
        ("pantothenicAcid", ["PANTAC"], 1), ("vitaminB6", ["VITB6"], 0.001), ("biotin", ["BIOT"], 1),
        ("folate", ["FOL"], 1), ("vitaminB12", ["VITB12"], 1), ("alcohol", ["ALC"], 1), ("water", ["WATER"], 1)]

# The BLS code's first letter is its main group.
GROUPS = {"B": "Bread", "C": "Cereals", "D": "Baked goods and snacks", "E": "Pasta", "F": "Fruit", "G": "Vegetables",
          "H": "Legumes and soy", "K": "Potatoes and starches", "M": "Dairy", "N": "Beverages",
          "P": "Alcoholic beverages", "Q": "Fats and Oils", "R": "Spices and Herbs", "S": "Sweets", "T": "Fish",
          "U": "Meat", "V": "Game and offal", "W": "Sausages and cured meat", "X": "Dishes", "Y": "Dishes and desserts"}


def sheet_rows(path):
    z = zipfile.ZipFile(path)
    shared = [''.join(t.text or '' for t in si.iter(M + "t"))
              for si in ET.fromstring(z.read("xl/sharedStrings.xml")).findall(M + "si")]
    for row in ET.fromstring(z.read("xl/worksheets/sheet1.xml")).iter(M + "row"):
        cells = {}
        for c in row.findall(M + "c"):
            col = 0
            for ch in re.match(r"[A-Z]+", c.get("r")).group():
                col = col * 26 + ord(ch) - 64
            v = c.find(M + "v")
            if v is not None:
                cells[col - 1] = shared[int(v.text)] if c.get("t") == "s" else v.text
            elif c.find(M + "is") is not None:
                cells[col - 1] = ''.join(t.text or '' for t in c.find(M + "is").iter(M + "t"))
        if cells:
            yield [cells.get(i, "") for i in range(max(cells) + 1)]


def code_id(code):
    """A stable integer for a BLS code ("C131000", "M5B1600"): the code read in base 36."""
    return int(code, 36)


def main(path, out="Strand/Resources/bls-foods.deflate"):
    rows = sheet_rows(path)
    header = next(rows)
    tag_col = {}
    for i, h in enumerate(header):            # each tag has three columns: value, origin, reference
        tag_col.setdefault(h.split(" ")[0], i)
    cats, out_rows = {}, []
    for r in rows:
        code, name = r[0].strip(), r[2].replace("\t", " ").replace("\xa0", " ").strip()
        if not re.fullmatch(r"[A-Z][0-9A-Z]{6}", code) or not name:
            continue
        def value(tags):
            vals = []
            for t in tags:
                raw = r[tag_col[t]] if tag_col[t] < len(r) else ""
                try:
                    vals.append(float(raw))
                except ValueError:
                    return None
            return sum(vals)
        if value(["ENERCC"]) is None:
            continue
        nums = []
        for _, tags, factor in COLS:
            v = value(tags)
            nums.append("" if v is None else "%g" % round(v * factor, 4))
        cat = GROUPS.get(code[0], "Other")
        cats.setdefault(cat, len(cats))
        out_rows.append("\t".join([str(code_id(code)), name, str(cats[cat])] + nums + [""]))
    head = ["\t".join(["#cats"] + sorted(cats, key=cats.get)), "\t".join(["#cols"] + [k for k, _, _ in COLS])]
    text = "\n".join(head + out_rows) + "\n"
    co = zlib.compressobj(9, zlib.DEFLATED, -15)
    open(out, "wb").write(co.compress(text.encode()) + co.flush())
    print(len(out_rows), "foods")


if __name__ == "__main__":
    main(sys.argv[1])
