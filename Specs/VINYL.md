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
- It is one of the three pictures in the full window player (VIN-013, D-094). `PlayerPicture` holds the choices.
- There is also a hidden way to it (VIN-016), which does not change the choice. This documentation does not say how to find it.
- It is drawn at the level of the record, but loud albums are turned down only half as many decibels (VIN-017, `VinylLevel.landscapeShare`). Only the height of the walls depends on the level.
- `FlightLand` turns the groove data of the whole album into the walls of a valley. The left wall follows the left channel, and the right wall the right one. What is beside the ship is what is heard now. Tracks that are not measured are calm.
- `SoundCharacter` puts the measurements of a track on a scale from 0 to 1, where ordinary music is in the middle. Each track has one value of each, so they change from track to track, over three seconds.
  - Hits per second and tempo make the speed, from 2 to 28 rows a second. The tempo counts up to half, as far as the beat is clear. Half or double of the measured tempo is used if it fits the hits clearly better. Calm music is meant to feel serene. The ground cannot follow the beat itself, because Kvil does not know where each beat is.
  - Bass gives broad mountains close to the ship, hardness steep walls, brightness small sharp tips, dynamics a bigger difference between quiet and loud, and harmony that moves a winding valley.
- The ground curves away, so that mountains come up over the horizon. Nothing is seen through them.
- A row must take more than two pictures to pass, or the ground would seem to roll backwards.
- `FlightShip` is a model made for Kvil. `FlightRenderer` draws everything from the place of the ship, so that a ship that stands still is a still picture. `FlightDisplay` follows the music and rests like the record does.
