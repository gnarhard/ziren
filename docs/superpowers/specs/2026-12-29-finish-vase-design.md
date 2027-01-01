# A vase when a routine is finished

The owner picked the vase from three scenes on 2026-12-29. Lines marked *(my call)* fill in what that choice left open.

## Why

The player used to close itself after the last exercise, the same as when you stop part way. Finishing should feel like something. It should also still be there when you pick the phone up, since the last exercise often ends with the screen off.

## What the singer sees

The player's screen changes to "Routine complete", the routine's name, its length and **Done**. Between them, on a potter's wheel:

1. A lump of clay spins and rises into a two-handled jar. *(my call)*
2. A brush paints it as it turns: black glaze, then the routine just sung, one figure per step. The brush follows the line of the notes, or goes over the top of an emblem.
3. On the last turn the figures go red, the player's colour for "sung", in the order they were sung.
4. The jar slows and stops with the last exercise in front and ΕΥΓΕ, "well done", on its neck. It gives a small hop, and two olive branches grow up beside it. *(my call: Athens gave painted jars as prizes)*

It takes about six seconds and makes no sound, so whatever was playing before can come straight back.

## Rules

- It shows when the last step ends by itself, or when Next moves past it. That is the only way out of a last step that is only text.
- **Stop routine**, Siri's stop and previews in the editor close as before. So does a player that was minimised: nothing pops up over another screen.
- It stays until Done, a swipe down, or another routine starts. Nothing needs a tap: the routine is already over.
- If the app is in the background, the animation starts when it is next on screen.
- With Reduce Motion the finished jar shows straight away.
- A step with no notes is painted as its emblem from the routine's frieze: an eye for a video, a songbird for a recording, an inscribed stone for text. (Added 2027-01-01. Before that it was a waveform or a flat base.)
- A routine with few steps repeats its figures round the jar, to at least six. A long one is thinned to twelve, as in lists.

## Approaches

- **Drawn in code from the time (chosen).** One `Canvas`, where every frame is worked out from the seconds since it began. It uses the singer's own routine, stays sharp at any size, and any moment can be looked at or tested.
- **A video or Lottie file.** It can't show the routine just sung, and Lottie is a new dependency.
- **A 3D model in SceneKit or RealityKit.** Real lighting and shadows would look wrong beside the app's flat black figures.

## Parts

- `Player.completed`: the routine that played to its end, until the screen has been closed.
- `Views/VaseShow.swift`: the timing and the shape of the jar, with no drawing in it.
- `Views/VaseEmblem.swift`: gets an emblem ready for the jar. It breaks the flat drawing into points close together, so VaseCanvas can bend it round the jar and cut it off at the brush, and finds the top edge for the brush to follow.
- `Views/VaseCanvas.swift`: draws one moment of it.
- `Views/FinishView.swift`: the screen.
