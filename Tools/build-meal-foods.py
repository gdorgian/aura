#!/usr/bin/env python3
"""Writes MealFoodValues.swift: USDA's values per 100 g for the foods the meal planner's recipes use.

The ids are read from MealFood.swift, the values from Strand/Resources/usda-foods.deflate (USDA FoodData Central,
public domain, built by build-usda-foods.py). Run it from the repo root after a food is added:
    python3 Tools/build-meal-foods.py
"""
import re, sys, zlib

ROOT = "Packages/StrandAnalytics/Sources/StrandAnalytics/"


def main():
    ids = re.findall(r'^\s*food\("\w+", (\d+),', open(ROOT + "MealFood.swift").read(), re.M)
    text = zlib.decompress(open("Strand/Resources/usda-foods.deflate", "rb").read(), -15).decode()
    head, rows = "", {}
    for line in text.split("\n"):
        if line.startswith("#cols"):
            head = "\t".join(["id", "usda"] + line.split("\t")[1:])
        elif line and line[0] != "#":
            f = line.split("\t")
            rows[f[0]] = "\t".join([f[0], f[1]] + f[3:36])
    missing = [i for i in ids if i not in rows]
    if missing:
        sys.exit("not in the USDA table: " + ", ".join(missing))
    out = ["// Made by Tools/build-meal-foods.py. Do not edit: change MealFood.swift and run it again.",
           "// USDA FoodData Central (public domain), per 100 g. A blank is a value USDA does not give.",
           "enum MealFoodValues {", '    static let table = #"""'] + [head] + [rows[i] for i in ids] + ['"""#', "}", ""]
    open(ROOT + "MealFoodValues.swift", "w").write("\n".join(out))
    print(len(ids), "foods")


main()
