# Appearance and motion

Use the default [Ragdoll illustration](ragdoll.png) as the visual reference for new breeds. Its blue eyes, seal points, ivory mittens and plume tail are the distinguishing features of this coat. Match its softly realistic painted fur, natural facial proportions, diffuse lighting, front-facing seated pose and relative scale. Keep a transparent silhouette, separate forelegs and pupil-free irises. Review the assembled pet at desktop size and at Large. Bombay pairs a sleek black coat with copper eyes. Label each cat with its English breed name followed by its Traditional Chinese breed name in full-width parentheses. All coats use the compact keyboard. In the pickup pose the right paw holds the mouse and the left holds the selected keyboard.

Buttermilk is an independent keyboard finish. KeyCap defines physical geometry and hardware codes. The board and printed legends face the cat. Popup glyphs face the viewer. The menu selects each style independently. Graphite supplies a dark deck with slate accents. A differently proportioned cat needs calibrated anchors. Additional physical keyboard layouts need their own key map.

# How one painting moves

`tools/build-rig.py` measures each seated illustration once and writes `rig.json`: iris ellipses, ear hinges, nose, chin, a tail spine and the seam where the body overlaps the tail. The seam starts as a rough hand-drawn line and snaps to the fur edge by dynamic programming. Nothing in the source art changes.

- **Tail.** The shader draws the painting twice. One pass keeps the body side of the seam, the other keeps the tail and mirrors visible fur into the part the body used to hide. Nine joints bend it.
- **Head.** The face is treated as a shallow dome with a raised muzzle, rotated in depth, and relit as it turns.
- **Eyes.** Pupils, fibres, rim and highlights are computed. Lids are grown from the fur just outside the painted rim, so they match every coat. Closed lids level out, because following the painted slant looks angry.
- **Fur.** A 21 × 21 sheet of springs takes strokes, typing and landings. Slow noise keeps loose fur drifting. `fluff` in the rig sets how much, and Sphynx has none.
- **Forelegs.** One textured ribbon follows a curve from shoulder to toes. The paw keeps its painted size however far the arm reaches.
- **Pickup.** The keyboard and mouse are baked into the pickup art, which swings as a double pendulum with its own spring sheet.

`CatMind` holds the moods and all motion, and knows nothing about AppKit. Time, input and the random seed come from outside, which makes films and checks repeatable. `CatRenderer` only draws. `PetView` connects both to the desktop.

# Frames and energy

Springs are integrated exactly, so motion does not depend on refresh rate. The display link runs at full rate only while something quick happens, at 30 fps for breathing, 20 asleep and 15 in Low Power Mode. A covered window stops drawing. The main thread also hosts the keyboard tap, so it skips a frame rather than wait for the GPU.

Shaders compile from source at launch because Xcode no longer includes the Metal toolchain by default.
