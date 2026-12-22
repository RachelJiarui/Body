# Body

(The Xcode project and code are still named *Mise*; the app shows up on the phone as **Body**.)

A small iPhone app for logging food, keeping track of what's in the fridge, and picking what to cook. It's a native SwiftUI app with no backend and no account. Everything stays on the phone (SwiftData). OpenAI is called only when you ask it to read a photo, estimate a meal or suggest meals, and it uses your own OpenAI API key.

## What it does

| Tab | What you do |
|---|---|
| **Today** | Type what you ate ("2 eggs", "1 cup blueberries"), scan a barcode, snap a nutrition label or a plate, or tap a saved meal. Shows calories, protein and fiber against your targets, plus %DV for iron, vitamin C and potassium, a 7-day habit strip and your streak. Swipe to delete; tap an entry to change it. |
| **Fridge** | Add groceries by typing ("eggs, spinach, salmon"), reading a receipt photo, or scanning items. Each item gets a guessed shelf life and a "past prime / eat soon / fresh" badge. Logging food that matches a fridge item uses up a quarter of it automatically, with undo. |
| **Meals** | "Cook next" ranks your saved meals by aging fridge items, foods you like, ♥ meals and your goal. "Suggest 3 meals" asks the AI for new ideas built from your fridge and seasonings. Save meals, see per-serving nutrition, and log one in a single tap. **Saved Recipes** holds recipes saved from TikTok, Instagram or recipe sites (see below). |
| **Me** | Weight log with chart and weekly trend, goal mode (lose / maintain / gain) that sets daily targets, liked foods, seasonings you keep, API keys, a daily reminder, and CSV export. |

### Where nutrition numbers come from (cheapest first)
1. **My foods**: anything you've logged before is cached, so repeats are free and instant.
2. **Barcode**: USDA FoodData Central (branded foods), falling back to Open Food Facts. Free.
3. **Typed whole foods**: a bundled table of 314 USDA SR Legacy foods with real household portions, matched offline ("½ avocado" → 100 g).
4. **Nutrition-label photo**: the AI reads the label. These are exact values.
5. **Loose text or a photo of a plate**: the AI estimates, and the entry is tagged **~est**.

### Saved Recipes (from TikTok, Instagram and recipe sites)
In TikTok or Instagram tap **Share → Body** (the first time, you may need to find Body under **More** in the share sheet). You can also tap **+ → Save recipe from link** in Meals and paste a link. The next time Body is open, the recipe appears under **Meals → Saved Recipes** with its ingredients and amounts, servings, numbered steps, nutrition, a thumbnail and a link back to the video. Guessed amounts and servings are marked with "~".

Saved Recipes are ordered by how much of each recipe is already in your Food tab (fridge, pantry, spices & sauces). Each row shows "Have 5 of 7 · need cream, basil", or "Have everything". This runs offline and costs nothing, and the order updates as your Food tab changes.

**Searching recipes.** The search bar at the top of Meals looks through saved recipes and your own meals at once, by name and by ingredient. It handles partial words ("chick"), small typos ("tikka masla") and UK/US names ("prawns" finds shrimp). Numbers in the search are read as limits per serving: "chicken under 500 cal 30g protein", "400-600 cal", "high protein". The results header repeats what it understood ("3 recipes · ≤ 500 kcal · ≥ 30 g protein"). Under the search bar:
- **Sort**: Best match (search relevance, then what you have), Most protein, Fewest calories, Most protein per calorie, A–Z.
- **Ingredients**: pick foods from your Food tab, from your recipes, or any food. Each shows how many recipes use it. Choose "Has all of these" or "Has any". Foods are compared by matching key, so "chicken" finds chicken thighs but not chicken broth.
- **Calories** and **Protein**: quick ranges or your own min/max, with a live "Show N recipes" count.
While you type, "Only with …" chips turn a typed food into an ingredient filter. Each result says which ingredients matched ("With salmon · have 2 of 5").

On a recipe, each ingredient shows whether you have it: ✓ you have it (with "You have: 10% Lean Beef" when your item's name differs), ≈ something similar (cherry vs Roma tomatoes), or ○ not in Food. The ingredient text itself is always shown exactly as saved.

**Matching keys.** Names are compared by their *matching key*, the plain food they are: "5% beef mince" and "Kirkland 93/7 Lean Ground Beef" are both `ground beef`. Keys come from you (strongest), the recipe import (the same AI call returns a key per ingredient, at no extra cost), or rules on the phone (drop amounts, percentages, prep and grade words, UK/US names, and fold onto the USDA table's food families). Each name's key is saved in a personal cache, so what the import learns about "beef mince" also applies to a Food item with that name.

- Tap a recipe ingredient, or open a Food item, to see its key. Tap **Matching key** for a type-to-filter list of every key (yours, then the food database); pick one, or type a new one.
- On an ingredient: **Not the same as …** stops that pair matching; **I have this…** picks the Food item it should match.
- **Me → gear → Matching keys** lists the whole cache. Swipe to reset a row to automatic.

How it reads a post, free sources first:
1. **The post's text.** TikTok video pages include the full caption *and* TikTok's own auto-captions of what's said. Instagram's public embed page has the full caption. Recipe sites publish schema.org Recipe data, and recipe links in a caption are followed.
2. **The video, only if that text isn't a whole recipe.** It's downloaded and read on the phone: on-screen text with Apple Vision, speech with Apple's on-device recognizer (OpenAI `gpt-4o-mini-transcribe` is the fallback when that isn't available), and 6 frames for the model. Photo carousels get the same OCR.
3. **One structured OpenAI call** (your chosen model, default GPT-6 Luna) merges everything into the recipe. Ingredient nutrition uses the USDA table where it can.

If a post is private or the recipe isn't in the post at all ("recipe in bio"), the import says so. Tap **Add video or text** to attach the video (save it from the app first) or paste the recipe, and it tries again. A video shared from Photos works too.

## Run it

Requirements: Xcode 16+ (built and tested with Xcode 27.3) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen generate
open Mise.xcodeproj
```

**On your iPhone:** signing is set to team `WP7LUUC385` with bundle ID `com.wp7luuc385.body` (in `project.yml`). Plug in the phone, choose it as the run destination, and press Run. From the command line:

```sh
xcodebuild -project Mise.xcodeproj -scheme Mise -configuration Release \
  -destination 'platform=iOS,name=<your iPhone>' -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates build
xcrun devicectl device install app --device <udid> build/DerivedData/Build/Products/Release-iphoneos/Mise.app
```

A development install from a paid account stays valid for about a year; reinstalling the same way renews it and keeps your data.

**Demo data (simulator):** in the Run scheme, add the launch argument `-seedDemo` to fill an empty store with a week of sample data. `-tab fridge|meals|me` opens a specific tab. Both work in Debug builds only.

### Turning on the AI features
Open **Me → AI & data** and paste an OpenAI API key (create one at [platform.openai.com/api-keys](https://platform.openai.com/api-keys); usage is billed to that OpenAI account). The key is stored in the iOS Keychain and sent only to `api.openai.com`. Requests use the Responses API with `store: false`. Everything else (typed foods, barcodes, the fridge, ranking, weight) works without a key.

An optional free [USDA API key](https://fdc.nal.usda.gov/api-key-signup) raises the barcode lookup limit. Without one the app uses Open Food Facts first and USDA's shared `DEMO_KEY`.

### Cost
The default model is **GPT-6 Luna** (`gpt-6-luna`, $0.10 / $0.50 per million input/output tokens):

| Action | Approx. cost |
|---|---|
| Label or plate photo | ~$0.0005 |
| Text estimate | ~$0.0003 |
| Receipt | ~$0.002 |
| 3 meal ideas | ~$0.002 |
| Saved recipe | ~$0.001 (+ ~$0.003/min only if on-device speech isn't available) |

Three AI logs a day plus a weekly receipt and a few idea requests comes to roughly **$0.10 a month**. Barcode and typed lookups are free. You can switch to GPT-6.1 Terra or GPT-6.2 Sol in settings for harder photos. They cost about 10× and 20× more, which can push a heavy month past $1.

## Tests

```sh
xcodebuild -project Mise.xcodeproj -scheme Mise \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

- 21 unit tests cover quantity parsing, the food table, fridge matching and shelf life, logging with undo, meal ranking, barcode parsing against real API fixtures, and OpenAI request/response handling.
- 2 UI tests log "2 eggs" in two taps and undo it, and add groceries to the fridge.
- 29 offline tests cover recipe import: link parsing, TikTok/Instagram/JSON-LD/WebVTT parsers (fixtures mirror the real pages), the caption check, on-screen text merging, evidence, recipe → meal and the share inbox. 2 UI tests cover a saved recipe's page and saving from a link.
- 5 live recipe tests read real public TikTok and Instagram posts (they also catch the sites changing their pages), import a TikTok recipe end to end, read a silent on-screen-text video, and test the transcription fallback: `TEST_RUNNER_LIVE_FETCH=1 TEST_RUNNER_OPENAI_API_KEY=sk-… xcodebuild … test -only-testing:MiseTests/LiveRecipeTests` (about 2¢).
- 5 live AI tests call OpenAI for real: text estimate, label, receipt, meal ideas, and each model in the picker. They are skipped unless you pass a key: `TEST_RUNNER_OPENAI_API_KEY=sk-… xcodebuild … test -only-testing:MiseTests/LiveAITests`. They use synthetic inputs and cost a few cents at most.

## Project layout

```
Mise/
  MiseApp.swift            app entry, tabs, DEBUG demo data
  Models.swift             SwiftData models + Nutrients
  Settings.swift           goals, targets, keys (Keychain), model choice
  Services/
    FoodDatabase.swift     offline USDA table, quantity parser, matching
    BarcodeService.swift   USDA FDC + Open Food Facts
    AIService.swift        OpenAI Responses API with strict structured outputs
    FridgeLogic.swift      shelf life, freshness, name matching
    RecipeSources.swift    TikTok / Instagram / web post readers and parsers
    VideoReader.swift      on-device OCR, speech, frames
    RecipeImporter.swift   import queue and pipeline, recipe → Meal
    RecipeRanker.swift     orders saved recipes by what's in Food
    FoodKeys.swift         matching keys: rules, the personal cache (MatchKey, NeverMatch), comparing keys
    Journal.swift          logging (+fridge draw-down, undo), reminders, meal ranking
  Views/                   one file per tab + shared components (SavedRecipesViews.swift)
Shared/RecipeInbox.swift   hand-off folder (App Group) between the share extension and the app
ShareExtension/            "Share → Body"
  Resources/whole_foods.json
tools/
  build_foods.py, foods.txt   regenerate whole_foods.json from USDA SR Legacy CSVs
  make_icon.swift             renders the app icon
```

To add foods to the offline table, download *SR Legacy* (CSV) from [FoodData Central](https://fdc.nal.usda.gov/download-datasets), add a line to `tools/foods.txt` (`Display name | regex on USDA description | aliases`), and run `python3 tools/build_foods.py <csv_dir> tools/foods.txt Mise/Resources/whole_foods.json`.
