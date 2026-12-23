# Check a recipe before adding it

Share a recipe link to Kinwall on iPhone, iPad or Android. On **Check the recipe**, check the
title and recipe details, then choose **Add to Kinwall**.

When Kinwall detects a recipe's type, **Type** starts on **Main dish**, **Side**, **Dessert** or
**Basic**, or on your family's own type when the recipe is already saved as one. Tap it to choose
another type before adding the recipe: the four built-in types come first, then your family's own
recipe types (made in Kinwall's Meals). Without a connection to read them, it lists just the
built-in types. The system picker follows the
phone's light or dark appearance and supports VoiceOver or TalkBack. Type labels are available in
English and German.

## For developers

The preview's optional `recipe.kind` uses `meal`, `side`, `dessert` or `basic`; `meal` is shown as
Main dish. Changing the picker sends `recipeKind` with the preview token on the save request.
The family's own types come from `GET /api/recipe-types` (`[{ id, name }]`), read when the card
opens; when that fails (offline, an older server) the picker lists the built-in types. Picking one
sends `customTypeId` (its `id`) instead of `recipeKind`, and the recipe is saved with that type
(on a Kinwall server that takes `customTypeId` on `POST /api/share`). `preview.recipe.customTypeId` says the saved recipe's own type, and the
picker starts on it. Leaving the choice alone keeps Kinwall's detected type and sends neither, so an
older server never sees `customTypeId`. Other kinds of shares never send a recipe
type.

With an older server that leaves out the detected type, the card has no Type picker and saves as
before, without `recipeKind`. An unrecognized future type also leaves the picker hidden. Servers
that do not support preview cards keep their existing immediate-save behavior.
