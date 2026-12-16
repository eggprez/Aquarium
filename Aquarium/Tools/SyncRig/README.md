# Calibrating an iPhone for Measure Apple TV sync

Apple doesn't say which moment of a frame a camera timestamp marks, or whether
a microphone timestamp already allows for the microphone's lag. Together that
could put every result from one iPhone model off by the same few milliseconds
(about 7 at most at 240 fps). This rig flashes a light and sounds a buzzer at
the same moment, so whatever gap the app reports is the phone's own.

**Not run yet (Dec 2026):** `SyncCalibration.measured` is empty, and the app
takes off the lag iOS reports for the microphone, as it always has.

## What it takes

- An Arduino-style board and a USB cable.
- Two LEDs of the same kind, white for preference, each with its own 220–330 Ω
  resistor: pin 8 (always lit) and pin 9 (the flash), to ground.
- A *passive* piezo buzzer: pin 10 to ground.
- A sheet of white paper.

Put the LEDs a few centimetres behind the paper, so that each lights its own
half from top to bottom. The steady one is there for the app to set its
exposure by, as a television's white is.

## Steps

1. Upload `SyncRig.ino`.
2. Dim the room. Hold the iPhone 10–15 cm from the paper, resting on
   something, with the lit paper filling the picture and the buzzer beside it.
3. Settings › Audio › Measure Apple TV sync › Measure. There is no code to
   read, so let it run out its 30 seconds.
4. Under Readings, check that Spread is under 1 ms, and note **Median**.
5. Do it five times. The medians should agree within 1 ms: take the middle one.
6. Add it in **seconds** to `SyncCalibration.measured` in
   `Aquarium/Player/SyncMeasure/SyncDetector.swift`, under the model that
   Readings shows on its "This iPhone" row. A median of +4.2 ms on an iPhone18,1
   is `"iPhone18,1": 0.0042`.

The number replaces the reported microphone lag, because the reading has that
lag in it already. Read it again after a major iOS release.
