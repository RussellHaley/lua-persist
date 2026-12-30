"""Music catalog and playlist set fixtures with independent Python oracles."""


from collections import Counter

def build(n):
    na = max(20, n // 100)
    nb = max(20, n // 10)
    artists = [(i, "artist" + str(i)) for i in range(1, na + 1)]
    albums = [(i, 1 + (i * 13) % na) for i in range(1, nb + 1)]
    tracks = []
    for i in range(1, n + 1):
        album = 1 + (i * 17) % nb
        tracks.append((i, album, album % 5 != 0, 60 + (i * 31) % 300))
    playlists = [(i, "playlist" + str(i)) for i in range(1, 11)]
    membership = []
    sets = {}
    size = n // 10
    for pair, percent in enumerate((0, 10, 50, 90, 100)):
        start = pair * 2 * size + 1
        overlap = size * percent // 100
        left = set(range(start, start + size))
        right = set(range(start + size - overlap, start + 2 * size - overlap))
        for pid, members in ((2 * pair + 1, left), (2 * pair + 2, right)):
            sets[pid] = members
            for tid in sorted(members):
                membership.append((len(membership) + 1, pid, tid))
    tables = {
        "artists": ({"name": "bytes"}, [], artists),
        "albums": ({"artistId": "integer"}, ["artistId"], albums),
        "tracks": ({"albumId": "integer", "played": "boolean", "duration": "integer"},
                   ["albumId", "played", ("albumPlayed","albumId","played")], tracks),
        "playlists": ({"name": "bytes"}, [], playlists),
        "membership": ({"playlistId": "integer", "trackId": "integer"},
                       ["playlistId", ("playlistTrack", "playlistId", "trackId")], membership),
    }
    cases = {
        "distinct_albums": (
            "SELECT DISTINCT albumId FROM tracks ORDER BY albumId LIMIT 20",
            sorted({r[1] for r in tracks})[:20]),
        "unplayed_albums": (
            "SELECT id FROM albums WHERE NOT EXISTS (SELECT 1 FROM tracks t WHERE t.albumId=albums.id AND t.played=1) ORDER BY id LIMIT 20",
            sorted(set(range(1, nb + 1)) - {r[1] for r in tracks if r[2]})[:20]),
        "distinct_artists": (
            "SELECT DISTINCT artistId FROM albums ORDER BY artistId LIMIT 20",
            sorted({r[1] for r in albums})[:20]),
    }
    for pair, percent in enumerate((0, 10, 50, 90, 100)):
        a, b = 2 * pair + 1, 2 * pair + 2
        for op, sqlop, result in (
            ("intersect", "INTERSECT", sets[a] & sets[b]),
            ("except", "EXCEPT", sets[a] - sets[b]),
            ("union", "UNION", sets[a] | sets[b]),
        ):
            cases[f"{op}_{percent}"] = (
                f"SELECT COUNT(*) FROM (SELECT trackId FROM membership WHERE playlistId={a} "
                f"{sqlop} SELECT trackId FROM membership WHERE playlistId={b})",
                [len(result)])
    counts = Counter(r[1] for r in tracks if not r[2])
    ordered = [v for i in sorted(counts)[:20] for v in (i,counts[i])]
    for method in ('stream_groups','materialized_groups'):
        cases[method] = ('SELECT albumId,count(*) FROM tracks WHERE played=0 GROUP BY albumId ORDER BY albumId LIMIT 20',ordered)
    return tables, cases
