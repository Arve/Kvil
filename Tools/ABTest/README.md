# ABTest

A small framework for tests of preference: two versions side by side, and the user says which is better. It is a tool for development. Kvil does not depend on it.

**The framework has:** the list of tests in random order, hidden sides (each version is on the left in half of the tests of a kind), the answers Left, Right and No Difference, going back, playing and scratching, one clock for both sides, and the result as JSON. It is saved after every answer. A test that was not ended goes on where it was, and an ended result is never written over.

**A test app has:** a type that follows `Experiment` (name, versions, trials, where to save, and how to prepare a trial), and views that follow `VersionView`, which show one version at a given moment. Put `TestView(experiment)` in a window.

**Tuning, with one version:** `TuneView` shows one picture and a slider for each `Parameter`, while a playlist plays. Every change is saved, and "End Test" closes the result. A test app gives it a `Tuning` (the parameters and where to save), the tracks, and a view that follows `TunedView`.

- Start the app directly, not from an `async` main function. Otherwise nothing is ever loaded.
- In an `MTKView`, use `currentDrawable` only inside the view's own `draw()`. Otherwise every picture can go to the same surface, and the window does not change. Counting drawn pictures does not show this: count those that macOS reports as shown.
- Keep test apps and results outside git if they hold names from someone's library.
- Never tell the user what separates the versions before the test has ended.

Tests: `swift test --package-path Tools/ABTest`. With only the Command Line Tools, SwiftPM may need the plugin path that `Scripts/test.sh` uses.
