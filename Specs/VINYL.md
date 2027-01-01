# Vinyl visualisation specification

Refer to section 10 of `../SPECIFICATION.md`.

Key invariants:
- Metal rendering, directly overhead.
- Procedural grooves with spotlight and ambient light.
- Runout groove visibly wider than lead-in groove.
- 12-inch records only.
- Up to 25 minutes: EP at 45 RPM.
- Over 25 minutes: LP at 33⅓ RPM.
- Long albums split into multiple discs/sides; never split tracks.
- The record turns over by itself: the surface simply changes. Opt-in: wait at the end of a side until the user presses a button, which is shown only then, or Play (D-074).
- The picture on that button is `Resources/turn-record.svg`.
- The label is the album cover (VIN-014).
- The record is drawn as if the album were cut at −16 LUFS (VIN-017, D-093). `VinylLevel` makes one value from the loudness and true peak of the whole album. The stored points are the square root of the level, so they are multiplied by the square root of the gain. Tracks that are not measured get an even surface, without the value.
- Clicking or dragging on the record places the spotlight (VIN-012).
- Visual groove modulation is illustrative, not a physical reconstruction.

## The synthwave landscape
- It is one of the four pictures in the full window player (VIN-013, D-094). `PlayerPicture` holds the choices.
- There is a hidden way to see any of the pictures alone in full screen (VIN-016). This documentation does not say how to find it.
- It is drawn at the level of the record, but loud albums are turned down only half as many decibels (VIN-017, `VinylLevel.landscapeShare`). Only the height of the walls depends on the level.
- `FlightLand` turns the groove data of the whole album into the walls of a valley. The left wall follows the left channel, and the right wall the right one. What is beside the ship is what is heard now. Tracks that are not measured are calm.
- `SoundCharacter` puts the measurements of a track on a scale from 0 to 1, where ordinary music is in the middle. Each track has one value of each, so they change from track to track, over three seconds.
  - Hits per second and tempo make the speed, from 2 to 28 rows a second. The tempo counts up to half, as far as the beat is clear. Half or double of the tempo, measured or chosen by the user (META-032), is used if it fits the hits clearly better. Calm music is meant to feel serene. The ground cannot follow the beat itself, because Kvil does not know where each beat is.
  - Bass gives broad mountains close to the ship, hardness steep walls, brightness small sharp tips, dynamics a bigger difference between quiet and loud, and harmony that moves a winding valley.
- The ground curves away, so that mountains come up over the horizon. Nothing is seen through them.
- A row must take more than two pictures to pass, or the ground would seem to roll backwards.
- `FlightShip` is a model made for Kvil. `FlightRenderer` draws everything from the place of the ship, so that a ship that stands still is a still picture. `FlightDisplay` follows the music and rests like the record does.

## The northern lights
- VIS-005, D-095. `AuroraSky` turns the groove data of the album into numbers for each tenth of a second: how bright the sky is (several seconds before and after count), the slow red light, how far the curtains have drifted, and what stands out. `AuroraRenderer` draws them.
- The curtains are first drawn as seen from above (`auroraCurtains`), and then looked at from the ground (`auroraLight`), towards the north. The horizon is just below the picture, so there is no landscape. A 16:9 picture shows about 8 to 64 degrees up. The projection is stereographic, which keeps the shape of constellations (`look` and `seen`). The stars come last (`auroraStar`).
- The stars are the real ones down to magnitude 6.5 (`NorthernStars`, `StarData`), fainter near the horizon and hidden by strong northern lights. They twinkle, most near the horizon. The sky turns around the pole, 69° up as in Kautokeino, once in a sidereal day (23 h 56 min). Both follow the clock and not the music. Nothing is drawn while the music is paused, so they stand still then too (VIN-013), and are in their right place when it goes on.
- A strong sound starts in the middle and runs outwards, the left channel to the left. Bass gives wide folds, brightness and hardness sharp rays, pace a faster drift, and harmony that moves more violet.
- The northern lights themselves follow only from the place in the album.
- `Scenery` is what `FlightDisplay` needs from a picture that follows the music. Another one needs only that, and a case in `PlayerPicture`.
