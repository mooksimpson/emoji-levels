# Emoji Levels

A Garmin watch face that shows your blood glucose as a big emoji, so you read
your situation at a glance instead of parsing a number.

A number never tells the whole story. 5.0 steady and 5.0 dropping like a stone
are the same digits and completely different situations. Emoji Levels picks a
face from your current reading **and** where it's heading, so a gentle drift
reads calm and a genuine plunge grabs you.

![The expressions](docs/expressions.png)

## What's on the face

- The time and your current reading with a trend arrow
- A dotted "comet" tracing the last hour, the bright head being right now
- A full-screen emoji behind it that reflects where you are and where you're going

<p>
  <img src="docs/watch-chill.png" width="240" alt="Chill, in range">
  <img src="docs/watch-excited.png" width="240" alt="Excited, bouncing back up">
  <img src="docs/watch-scared.png" width="240" alt="Scared, dropping low">
</p>

The face is chosen from the value and direction together. Being high and
dropping reads as a positive (you're fixing it), not a crisis. Each mood has a
milder and a stronger face, and the sharper the move, the stronger the face.

## Where it gets your glucose

Pick one in the build settings:

- **xDrip+** on an Android phone, read over its local inbound web service
  (`127.0.0.1:17580`). No internet needed. This is the setup the author runs.
- **Dexcom Share**, with your Share username and password.

The watch pulls the reading through your phone's Garmin Connect app either way.

## Build it for your watch

You don't need to publish anything, you sideload a `.prg` file. Two ways to get one:

**Let GitHub build it.** Fork this repo. Every push runs the workflow in
`.github/workflows/build.yml`, which builds the face and drops the `.prg` in the
`ready/` folder (and as a downloadable Actions artifact). Grab
`ready/EmojiLevels-<device>.prg`.

**Build locally.** Install the free [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/),
then:

```
monkeyc -f monkey.jungle -d fenix847mm -o EmojiLevels.prg -y <your-developer-key>.der
```

Then copy the `.prg` onto the watch's `GARMIN/Apps` folder over USB, and pick
it as your watch face.

## Make it yours

A sideloaded face can't be configured from the phone, so set your choices in
`resources/settings/properties.xml` **before** building:

- `bgSource` — `0` for xDrip+, `1` for Dexcom Share (fill in `dexUser` / `dexPass`)
- `mmol` — `true` for mmol/L, `false` for mg/dL
- `low` / `high` — your target range, always in mg/dL (70 = 3.9 mmol/L, 180 = 10.0 mmol/L)

**Another watch?** Change `fenix847mm` in `manifest.xml` to your device id (and
in the build command), then rebuild. The layout scales to the screen. Emoji
look best on the colour (AMOLED) models.

**Tune the moods?** The logic lives in `classify()` in
`source/EmojiView.mc`, thresholds are in mg/dL and plain to read.

## How it works, briefly

A background service runs every 5 minutes (the fastest Garmin allows), fetches
the last hour of readings from your chosen source, and stores them. The face
draws the comet, classifies the mood from the latest value and trend, loads the
matching emoji bitmap, and draws it with the time, reading and arrow on top.

## Credits

- Emoji artwork: [Google Noto Emoji](https://github.com/googlefonts/noto-emoji),
  Apache License 2.0.
- Glucose data comes from [xDrip+](https://github.com/NightscoutFoundation/xDrip)
  or the Dexcom Share service. This project isn't affiliated with either.

## Not a medical device

This is a glanceable companion built for fun, not a medical device, and it isn't
approved by anyone. Make real decisions off your actual CGM and pump, not a
cartoon face. Readings can be late, wrong, or missing.

## Licence

Code is MIT, see [LICENSE](LICENSE). Bundled Noto Emoji artwork is Apache 2.0.
