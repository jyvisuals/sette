#!/usr/bin/env python3
"""Make a private, portable Sette import. All matching runs offline."""

import argparse
import contextlib
import os
from pathlib import Path
import re
import shutil
import sqlite3
import tempfile
from urllib.parse import urlsplit, urlunsplit
import zipfile

COLUMNS = {
    'SJPodcast': """uuid, title, author, podcastCategory, subscribed, addedDate,
        primaryColor, backgroundColor, playbackSpeed, overrideGlobalEffects,
        startFrom, wasDeleted, isPrivate""",
    'SJEpisode': """uuid, podcastUuid, title, publishedDate, duration, playedUpTo,
        playingStatus, lastPlaybackInteractionDate, archived, wasDeleted, downloadUrl,
        episodeDescription""",
    'SJPlaylistEpisode': 'episodeUuid, episodePosition, playlist_id, wasDeleted',
}


def norm(value):
    return re.sub(r'[\W_]+', '', (value or '').lower().replace('&', 'and'))


def address(value):
    try:
        parts = urlsplit(value or '')
        if parts.hostname and not parts.username and parts.scheme in ('http', 'https'):
            return parts
    except ValueError:
        pass
    return urlsplit('')


def identity(value):
    parts = address(value)
    return (parts.hostname or '').removeprefix('www.') + parts.path.rstrip('/')


def match_feeds(source, catalog):
    """Require corroborating metadata. Leave ambiguous copies unlinked."""
    shows = {s['uuid']: s for s in source.execute(
        'SELECT uuid,title,author,podcastUrl,latestEpisodeDate,isPrivate FROM SJPodcast WHERE subscribed AND NOT wasDeleted')}
    wanted = {norm(s['title']) for s in shows.values() if not s['isPrivate']}
    latest = {r[0]: identity(r[1]) for r in source.execute("""
        SELECT podcastUuid, downloadUrl, max(publishedDate) FROM SJEpisode GROUP BY podcastUuid""")}
    candidates = {}
    # A publisher can rename a show. An exact HTTPS enclosure match with a
    # long path, plus another signal below, can still identify the same feed.
    by_audio, known_audio = {}, {}
    for uid, raw in source.execute('SELECT podcastUuid,downloadUrl FROM SJEpisode'):
        if uid not in shows or shows[uid]['isPrivate']:
            continue
        key = identity(raw)
        if '/' not in key or len(key.split('/', 1)[-1]) < 14:
            continue
        # Two feeds can carry the same syndicated item. Ignore ambiguous URLs.
        if by_audio.setdefault(key, uid) != uid:
            by_audio[key] = None
        known_audio.setdefault(uid, set()).add(key)
    with contextlib.closing(sqlite3.connect(catalog.resolve().as_uri() + '?mode=ro&immutable=1', uri=True)) as index:
        index.execute("PRAGMA trusted_schema=OFF")
        ids = {}
        for pid, title, audio in index.execute("SELECT id,title,newestEnclosureUrl FROM podcasts WHERE dead=0"):
            key = norm(title)
            if key in wanted:
                ids[pid] = key
            elif audio:
                path = audio.partition('?')[0].partition('#')[0].split('://')[-1].removeprefix('www.').rstrip('/')
                if by_audio.get(path):
                    ids[pid] = norm(shows[by_audio[path]]['title'])
        index.row_factory = sqlite3.Row
        for pid in ids:
            row = index.execute("""SELECT title, itunesAuthor, itunesId, link, url, imageUrl, newestEnclosureUrl,
                newestItemPubdate, duplicateOf FROM podcasts WHERE id=?""", (pid,)).fetchone()
            candidates.setdefault(ids[pid], []).append(row)
    matches = {}
    for uid, s in shows.items():
        if s['isPrivate']:
            continue
        choices = {}
        for row in candidates.get(norm(s['title']), []):
            url = address(row['url'])
            if not url.hostname:
                continue
            same_author = bool(norm(s['author'])) and norm(s['author']) == norm(row['itunesAuthor'])
            same_site = bool(identity(s['podcastUrl'])) and identity(s['podcastUrl']) == identity(row['link'])
            path = identity(row['newestEnclosureUrl'])
            latest_audio = bool(latest.get(uid)) and latest[uid] == path
            same_audio = latest_audio or (by_audio.get(path) == uid and path in known_audio.get(uid, ()))
            date = float(s['latestEpisodeDate'] or 0)
            if date > 1e11:
                date /= 1000
            same_date = date > 0 and abs(date - (row['newestItemPubdate'] or 0)) < 90
            same_title = norm(row['title']) == norm(s['title'])
            if not same_title and not (same_audio and (same_site or same_date or same_author)):
                continue
            if not (same_author or latest_audio or (same_audio and (same_site or same_date)) or (same_site and same_date)):
                continue
            score = (100 * latest_audio + 45 * same_audio + 30 * same_author + 20 * same_site + 10 * same_date
                     + 3 * bool(row['itunesId']) + (url.scheme == 'https') - 5 * bool(row['duplicateOf']))
            feed = urlunsplit(url._replace(scheme='https', fragment=''))
            image = address(row['imageUrl'])
            art = urlunsplit(image._replace(scheme='https', fragment='')) if image.hostname else ''
            choices[feed] = score, art
        ranked = sorted(choices, key=lambda k: choices[k][0], reverse=True)
        if ranked and (len(ranked) == 1 or choices[ranked[0]][0] > choices[ranked[1]][0]):
            matches[uid] = ranked[0], choices[ranked[0]][1]
    return matches


def extract_database(archive, folder):
    path = folder / 'source.sqlite3'
    with zipfile.ZipFile(archive) as z:
        names = [n for n in z.namelist() if n.lower().endswith('.sqlite3')]
        if len(names) != 1:
            raise ValueError('Expected one Pocket Casts database.')
        for suffix in ('', '-wal'):
            name = names[0] + suffix
            if name in z.namelist():
                if z.getinfo(name).file_size > 512 * 1024 * 1024:
                    raise ValueError('The database is too large.')
                with z.open(name) as reader, open(str(path) + suffix, 'wb') as out:
                    shutil.copyfileobj(reader, out)
    return path


def prepare(archive, output, index=None, deep=None):
    if output.suffix.lower() != '.sette':
        raise ValueError('Choose a .sette output file outside your source checkout.')
    if Path(__file__).resolve().parents[1] in output.resolve().parents:
        raise ValueError('Write the private library outside the source repository.')
    labels = {norm(line) for line in deep.read_text().splitlines() if line.strip()} if deep else set()
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        folder = Path(temp)
        raw = extract_database(archive, folder)
        clean = folder / 'library.sqlite3'
        with contextlib.closing(sqlite3.connect(raw.as_uri() + '?mode=ro', uri=True)) as source, \
                contextlib.closing(sqlite3.connect(clean)) as dest:
            source.row_factory = sqlite3.Row
            source.execute('PRAGMA trusted_schema=OFF')
            feeds = match_feeds(source, index) if index else {}
            for table, cols in COLUMNS.items():
                fields = cols.split(',')
                dest.execute(f'CREATE TABLE {table} ({cols})')
                placeholders = ','.join('?' * len(fields))
                where = ' WHERE playlist_id = 1' if table == 'SJPlaylistEpisode' else ''
                rows = source.execute(f'SELECT {cols} FROM {table}{where}')
                dest.executemany(f'INSERT INTO {table} VALUES({placeholders})', rows)
            dest.execute('CREATE TABLE SetteFeed (uuid TEXT PRIMARY KEY, feed TEXT, art TEXT, deep INTEGER)')
            for uid, title in source.execute('SELECT uuid,title FROM SJPodcast'):
                link, art = feeds.get(uid, ('', ''))
                dest.execute('INSERT INTO SetteFeed VALUES(?,?,?,?)',
                             (uid, link, art, int(norm(title) in labels) if deep else None))
            dest.commit()
            stats = [dest.execute(f'SELECT count(*) FROM {table}').fetchone()[0]
                     for table in ('SJPodcast WHERE subscribed=1', 'SJEpisode', 'SJPlaylistEpisode',
                                   "SetteFeed WHERE feed != ''", "SetteFeed WHERE deep=1")]
        bundled = folder / 'portable.sette'
        with zipfile.ZipFile(bundled, mode='w', compression=zipfile.ZIP_DEFLATED, compresslevel=5) as bundle:
            bundle.write(clean, 'library.sqlite3')
        bundled.chmod(0o600)
        os.replace(bundled, output)
        return stats


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path, help='Original Pocket Casts export ZIP')
    parser.add_argument('output', type=Path, help='Private .sette file, outside the source repository')
    parser.add_argument('--index', type=Path, help='Optional local Podcast Index SQLite catalog')
    parser.add_argument('--deep', type=Path, help='Optional list of deep shows, one name per line')
    args = parser.parse_args()
    os.umask(0o077)
    counts = prepare(args.archive, args.output.absolute(), args.index, args.deep)
    print('Subscriptions: %d, episodes: %d, old queue: %d, feed matches: %d, deep: %d' % tuple(counts))
