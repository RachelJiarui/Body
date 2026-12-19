"""Resolve curated food list against USDA SR Legacy CSVs -> compact JSON for the app.
Usage: python3 -I build_foods.py <sr_csv_dir> <foods.txt> <out.json>
"""
import csv, json, re, sys
from collections import defaultdict

src, listfile, out = sys.argv[1], sys.argv[2], sys.argv[3]
NUT = {1008: "kcal", 1003: "p", 1079: "fib", 2000: "sug", 1063: "sug_nlea", 1093: "na", 1092: "k"}
# SR Legacy has no sugar value for these; use the closest SR record that does (kcal-scaled when moisture differs).
SUGAR_FALLBACK = {
    "Napa cabbage": 0.83,
    "Tofu, firm": 1.1,
    "Sushi rice": 0.05,
    "Soba noodles": 0.9,
    "Farro": 2.56,
    "English muffin": 1.68,
    "Pancakes": 8.1,
    "Waffles": 5.0,
    "Rice cakes": 0.87,
    "Trail mix": 22.8
}


foods, category = {}, {}
for r in csv.DictReader(open(f"{src}/food.csv")):
    foods[r["fdc_id"]] = r["description"]
    category[r["fdc_id"]] = int(r["food_category_id"] or 0)

# USDA food category id -> the app's high-level group.
GROUP = {9: "fruit", 11: "veg", 16: "legume", 5: "protein", 7: "protein", 10: "protein", 13: "protein", 15: "protein", 17: "protein",
         1: "dairy", 12: "nuts", 20: "grain", 8: "grain", 18: "grain", 4: "fat", 2: "herb"}
# Superfood = a whole, minimally processed food from one of six families that research consistently links to
# better long-term health and that packs a lot of fiber, protein, vitamins, minerals or omega-3 into its calories.
SUPERFOOD = {
    "leafy greens": r"^(spinach|kale|swiss chard|collard greens|arugula|mixed greens|bok choy|romaine lettuce)\b",
    "cruciferous vegetables": r"^(broccoli|brussels sprouts|cauliflower|cabbage|red cabbage|napa cabbage)\b",
    "berries": r"^(blueberries|strawberries|raspberries|blackberries|frozen mixed berries)$",
    "beans & lentils": r"^(black beans|chickpeas|lentils|kidney beans|pinto beans|white beans|black-eyed peas|split peas|edamame|tempeh|natto)$",
    "oily fish": r"^(salmon|wild salmon|salmon, raw|canned salmon|sardines|mackerel|trout|anchovies)$",
    "nuts & seeds": r"^(almonds|walnuts|pistachios|pecans|hazelnuts|brazil nuts|cashews|chia seeds|flaxseed|hemp seeds|pumpkin seeds|sunflower seeds)$",
}
def superfood(name):
    return any(re.search(rx, name, re.I) for rx in SUPERFOOD.values())

def group(fid, desc):
    if category[fid] == 1 and desc.startswith("Egg"):
        return "protein"
    return GROUP.get(category[fid], "other")
units = {r["id"]: r["name"] for r in csv.DictReader(open(f"{src}/measure_unit.csv"))}
nutr = defaultdict(dict)
for r in csv.DictReader(open(f"{src}/food_nutrient.csv")):
    nid = int(r["nutrient_id"])
    if nid in NUT:
        nutr[r["fdc_id"]][NUT[nid]] = float(r["amount"])
portions = defaultdict(list)
for r in csv.DictReader(open(f"{src}/food_portion.csv")):
    portions[r["fdc_id"]].append(r)

def label(p):
    amt = float(p["amount"] or 1)
    amt_s = ("%g" % amt)
    unit = units.get(p["measure_unit_id"], "")
    mod = (p["modifier"] or p["portion_description"] or "").strip()
    mod = re.sub(r"\s*\((?:[^()]*)\)", "", mod).strip()   # drop parentheticals
    mod = mod.replace("  ", " ").strip(" ,")
    if unit in ("undetermined", ""):
        txt = f"{amt_s} {mod}"
    else:
        txt = f"{amt_s} {unit}" + (f", {mod}" if mod else "")
    txt = re.sub(r"\s+", " ", txt).strip()
    txt = txt.replace("tablespoon", "tbsp").replace("teaspoon", "tsp").replace("NLEA serving", "serving").replace("NLEA Serving", "serving")
    return txt[:40]

OVERRIDES = {  # name -> (label, grams) default serving when USDA's portions are awkward
    "Chicken breast": ("4 oz", 113), "Chicken breast, raw": ("4 oz", 113), "Chicken thigh, raw": ("4 oz", 113),
    "Sourdough bread": ("1 slice", 50), "White bread": ("1 slice", 28), "Whole wheat bread": ("1 slice", 32),
    "Multigrain bread": ("1 slice", 26), "Rye bread": ("1 slice", 32),
    "Tofu, firm": ("3 oz", 85), "Tofu, extra firm": ("3 oz", 85), "Tofu, soft": ("3 oz", 85), "Tempeh": ("3 oz", 85),
    "Greek yogurt, whole milk plain": ("1 container", 170), "Salmon": ("1 fillet (6 oz)", 170),
    "Wild salmon": ("1 fillet (6 oz)", 170), "Salmon, raw": ("4 oz", 113), "Tuna steak": ("4 oz", 113),
    "Avocado": ("0.5 avocado", 100), "Spinach": ("2 cups", 60), "Mixed greens": ("2 cups", 72), "Arugula": ("2 cups", 40),
    "Kale": ("2 cups", 42), "Romaine lettuce": ("2 cups", 94), "Pasta": ("1 cup", 140), "Rotisserie chicken": ("4 oz", 113),
    "Deli turkey": ("2 oz", 56), "Ham": ("2 oz", 56), "Coffee": ("1 cup", 237), "Tea": ("1 cup", 237), "Espresso": ("1 shot", 30),
    "Beer": ("12 fl oz", 356), "Red wine": ("5 fl oz", 147), "White wine": ("5 fl oz", 147), "Cola": ("12 fl oz", 368),
    "Doritos (nacho cheese)": ("1 bag (1.75 oz)", 49.6), "Honey": ("1 tbsp", 21), "Ramen noodles": ("1 package", 85),
    "Whey protein powder": ("1 scoop", 32),
}

OVERRIDES.update({
    "Egg": ("1 large", 50), "Strawberries": ("1 cup", 144), "Mango": ("1 cup pieces", 165), "Pineapple": ("1 cup chunks", 165),
    "Watermelon": ("1 cup diced", 152), "Grapes": ("1 cup", 151), "Orange juice": ("1 cup", 248), "Apricot": ("1 apricot", 35),
    "Raisins": ("1 oz", 28.4), "Figs, dried": ("1 oz", 28.4), "Croissant": ("1 medium", 57), "Saltine crackers": ("5 crackers", 15),
    "Popcorn": ("3 cups", 24), "Graham crackers": ("2 squares", 14), "Dark chocolate": ("1 oz", 28.4), "Pork tenderloin": ("3 oz", 85),
    "Leeks": ("1 cup", 89), "Canned tomatoes": ("0.5 cup", 120), "Pickles": ("1 spear", 35), "Olives": ("5 large", 22),
    "Jalapeno": ("1 pepper", 14), "Celery": ("1 stalk", 40), "Potato": ("1 medium", 173), "Broccoli": ("1 cup chopped", 91),
    "Pepperoni": ("10 slices", 20), "Chicken wings": ("3 oz", 85), "Natto": ("0.5 cup", 88), "Granola": ("0.5 cup", 61),
    "Trail mix": ("0.25 cup", 37.5), "Seaweed (nori)": ("1 sheet", 2.6), "Parmesan": ("2 tbsp", 10), "Cottage cheese, lowfat": ("0.5 cup", 113),
    "Ricotta, part-skim": ("0.25 cup", 62), "Butter": ("1 tbsp", 14.2), "Cream cheese": ("2 tbsp", 29), "Sour cream": ("2 tbsp", 24),
    "Olive oil": ("1 tbsp", 13.5), "Avocado oil": ("1 tbsp", 14), "Coconut oil": ("1 tbsp", 13.6), "Canola oil": ("1 tbsp", 14),
    "Sesame oil": ("1 tsp", 4.5), "Ghee": ("1 tbsp", 12.8), "Mayonnaise": ("1 tbsp", 13.8), "Italian dressing": ("2 tbsp", 29),
    "Balsamic vinegar": ("1 tbsp", 16), "Ketchup": ("1 tbsp", 17), "Mustard": ("1 tsp", 5), "BBQ sauce": ("2 tbsp", 34),
    "Teriyaki sauce": ("1 tbsp", 18), "Peanut butter": ("2 tbsp", 32), "Almond butter": ("2 tbsp", 32), "Maple syrup": ("1 tbsp", 20),
    "Sugar": ("1 tsp", 4.2), "Brown sugar": ("1 tsp", 4.6), "Cocoa powder": ("1 tbsp", 5.4), "Whipped cream": ("2 tbsp", 7.5),
    "Miso": ("1 tbsp", 17), "Hummus": ("2 tbsp", 30), "Salsa": ("2 tbsp", 36), "Tomato paste": ("1 tbsp", 16), "Tahini": ("1 tbsp", 15),
    "Almonds": ("1 oz", 28.4), "Peanuts": ("1 oz", 28.4), "Pistachios": ("1 oz", 28.4), "Macadamia nuts": ("1 oz", 28.4),
    "Hazelnuts": ("1 oz", 28.4), "Brazil nuts": ("1 oz", 28.4), "Pine nuts": ("1 tbsp", 8.6), "Flaxseed": ("1 tbsp", 10.3),
    "Sunflower seeds": ("1 oz", 28.4), "Pumpkin seeds": ("1 oz", 28.4), "Sesame seeds": ("1 tbsp", 9), "Chia seeds": ("1 tbsp", 12),
    "Heavy cream": ("1 tbsp", 15), "Half and half": ("2 tbsp", 30), "Coconut, shredded": ("2 tbsp", 10), "Dried cranberries": ("0.25 cup", 40),
    "Lemon juice": ("1 tbsp", 15), "Lime juice": ("1 tbsp", 15), "Garlic": ("1 clove", 3), "Basil": ("5 leaves", 2.5),
})
PRIORITY = [
    (r"^1 medium\b", 10), (r"^1 large\b", 9), (r"^1 (slice|fruit|clove|bagel|container|bar|cookie|date|thigh|fillet|tortilla|muffin|pita|wing|drumstick|link|patty|frank|piece|pancake|waffle|croissant|egg|serving)\b", 9),
    (r"^3 oz$", 8), (r"^1 cup$", 7), (r"^1 cup, whole", 7), (r"^2 tbsp$", 6), (r"^1 tbsp$", 6), (r"^1 oz$", 5), (r"^0\.5 cup$", 5), (r"^1 cup\b", 3),
]
def score(l):
    for rx, s in PRIORITY:
        if re.search(rx, l): return s
    return 0

# Sections whose foods are seasonings (the Food tab's Spices & sauces suggests these first), and the default
# serving those sections prefer.
SEASONING_SECTIONS = {"Fats, oils & condiments", "Spices & herbs", "Sauces & condiments"}
NOT_SEASONINGS = {"Sugar", "Brown sugar"}
PREFERRED_PORTION = {"Spices & herbs": r"^1 tsp\b", "Sauces & condiments": r"^1 tbsp\b"}

rows, missing, seen = [], [], set()
section = ""
for line in open(listfile):
    line = line.strip()
    if line.startswith("## "):
        section = line[3:].strip()
        continue
    if not line or line.startswith("#"):
        continue
    parts = [x.strip() for x in line.split("|")]
    name, pat = parts[0], parts[1]
    aliases = [a.strip().lower() for a in parts[2].split(",")] if len(parts) > 2 and parts[2] else []
    rx = re.compile(pat, re.I)
    cands = [(len(d), fid, d) for fid, d in foods.items() if rx.search(d)]
    if not cands:
        missing.append((name, pat)); continue
    _, fid, desc = sorted(cands)[0]
    n = nutr[fid]
    if "kcal" not in n:
        missing.append((name, pat + "  [no kcal]")); continue
    ps = sorted(portions[fid], key=lambda p: int(p["seq_num"] or 99))
    seen_l, plist = set(), []
    for p in ps:
        g = float(p["gram_weight"] or 0)
        if g <= 0: continue
        l = label(p)
        if l in seen_l: continue
        seen_l.add(l); plist.append({"l": l, "g": round(g, 1)})
    plist = [p for p in plist if not re.match(r"^1 unit\b", p["l"])]
    if name in OVERRIDES:
        l, g = OVERRIDES[name]
        plist = [{"l": l, "g": g}] + [p for p in plist if p["l"] != l]
    elif section in PREFERRED_PORTION and any(re.match(PREFERRED_PORTION[section], p["l"]) for p in plist):
        best = next(i for i, p in enumerate(plist) if re.match(PREFERRED_PORTION[section], p["l"]))
        plist.insert(0, plist.pop(best))
    elif plist:
        best = max(range(len(plist)), key=lambda i: (score(plist[i]["l"]), -i))
        plist.insert(0, plist.pop(best))
    if name.lower() in seen:
        missing.append((name, "DUPLICATE NAME")); continue
    seen.add(name.lower())
    rows.append({
        "n": name, "a": aliases, "src": f"USDA SR {fid}", "g": group(fid, desc), **({"sf": True} if superfood(name) else {}),
        **({"sp": True} if section in SEASONING_SECTIONS and name not in NOT_SEASONINGS else {}),
        "kcal": round(n.get("kcal", 0), 1), "p": round(n.get("p", 0), 2), "fib": round(n.get("fib", 0), 2),
        "sug": round(n.get("sug", n.get("sug_nlea", SUGAR_FALLBACK.get(name, 0))), 2), "na": round(n.get("na", 0), 0), "k": round(n.get("k", 0), 0),
        "u": plist[:8],
    })
    print(f"{name[:28]:28} <- {desc[:80]:80} {n.get('kcal',0):6.0f}kcal  {plist[0]['l'] + ' = ' + str(plist[0]['g']) + 'g' if plist else 'NO PORTION'}")

json.dump(rows, open(out, "w"), separators=(",", ":"), ensure_ascii=False)
print(f"\n{len(rows)} foods written; {len(missing)} missing:")
for m in missing: print("  MISSING", m)
