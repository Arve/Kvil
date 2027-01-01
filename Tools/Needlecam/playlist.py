# The user's most played tracks, one for each artist with a track played twice or more. Reads the library only.
import sqlite3, json, os
db = sqlite3.connect(f"file:{os.path.expanduser('~')}/Library/Application Support/Kvil/Library.sqlite?mode=ro", uri=True)
seen, out = set(), []
for id, path, title, artist, dur, lufs, peak, plays in db.execute("""
  WITH pt AS (SELECT track_id, count(*) n FROM plays GROUP BY track_id),
       pa AS (SELECT t.album_id a, count(*) n FROM plays p JOIN tracks t ON t.id = p.track_id GROUP BY 1)
  SELECT t.id, t.path, t.title, t.artist, t.duration, m.loudness, m.true_peak, pt.n
  FROM pt JOIN tracks t ON t.id = pt.track_id JOIN pa ON pa.a = t.album_id JOIN measurements m ON m.track_id = t.id
  WHERE pt.n >= 2 AND t.duration > 30 AND t.missing_since IS NULL ORDER BY pt.n DESC, pa.n DESC, t.id"""):
    if artist in seen or not os.access(path, os.R_OK): continue
    seen.add(artist)
    # As VIN-017, but for the track: -16 LUFS, never above 0 dBTP.
    out.append(dict(id=id, path=path, title=title, artist=artist, loudness=lufs, plays=plays, gain=min(-16 - lufs, -peak)))
    print(plays, artist, '-', title, round(out[-1]['gain'], 1))
json.dump(out, open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'Data/playlist.json'), 'w'))
print(len(out))
