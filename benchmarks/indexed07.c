/* Disposable SQLite+C control for the regular-index comparison. */
#include <assert.h>
#include <sqlite3.h>
#include <stdio.h>
#include <string.h>
#include "meter.h"
#include "sqlite-traffic07.h"

static sqlite3 *db;
static int groups = 64;
static int group_size, large_groups;
static enum { CYCLIC, GROUPED, RANDOM, SKEWED } distribution;

enum { SINGLE_EDITS = 30, RANGE_ROWS = 20 };

static void sql(const char *text) {
    if (sqlite3_exec(db, text, NULL, NULL, NULL) != SQLITE_OK) {
        fprintf(stderr, "%s\n", sqlite3_errmsg(db));
        exit(1);
    }
}

static sqlite3_stmt *prepare(const char *text) {
    sqlite3_stmt *s = NULL;
    if (sqlite3_prepare_v2(db, text, -1, &s, NULL) != SQLITE_OK) {
        fprintf(stderr, "%s: %s\n", text, sqlite3_errmsg(db));
        exit(1);
    }
    return s;
}

static void stepped(sqlite3_stmt *s) {
    assert(sqlite3_step(s) == SQLITE_DONE);
    assert(sqlite3_reset(s) == SQLITE_OK);
}

/* Keep the group mapping identical to indexed07.lua. Unsigned multiplication wraps. */
static int group_of(int id) {
    if (distribution == CYCLIC) return id % groups;
    if (distribution == GROUPED) {
        int offset = id - 1;
        int cutoff = (group_size + 1) * large_groups;
        if (offset < cutoff) return offset / (group_size + 1);
        return large_groups + (offset - cutoff) / group_size;
    }
    uint32_t h = (uint32_t)id;
    h = (h ^ (h >> 16)) * UINT32_C(0x45d9f3b);
    h = (h ^ (h >> 16)) * UINT32_C(0x45d9f3b);
    h = (h ^ (h >> 16)) & UINT32_C(0x7fffffff);
    if (distribution == RANDOM) return h % groups;
    return h % 5 ? 0 : 1 + (h / 5) % (groups - 1);
}

enum { WINDOW = 20 };

typedef struct {
    int count, ids[WINDOW];
} Latest;

static Latest *latest_windows(int n) {
    Latest *latest = calloc((size_t)groups, sizeof *latest);
    assert(latest);
    if (distribution == CYCLIC) {
        for (int group = 0; group < groups; ++group) {
            Latest *window = &latest[group];
            for (int id = n - (n + groups - group) % groups;
                 id > 0 && window->count < WINDOW; id -= groups)
                window->ids[window->count++] = id;
        }
    } else if (distribution == GROUPED) {
        int last = n;
        for (int group = groups - 1; group >= 0; --group) {
            int count = group_size + (group < large_groups);
            Latest *window = &latest[group];
            window->count = count < WINDOW ? count : WINDOW;
            for (int j = 0; j < window->count; ++j) window->ids[j] = last - j;
            last -= count;
        }
    } else {
        int remaining = groups;
        for (int id = n; id > 0 && remaining; --id) {
            Latest *window = &latest[group_of(id)];
            if (window->count < WINDOW) {
                window->ids[window->count++] = id;
                if (window->count == WINDOW) --remaining;
            }
        }
    }
    return latest;
}

static void row(sqlite3_stmt *s, int id, int key, int value) {
    char body[32];
    snprintf(body, sizeof body, "%08d-message", id);
    assert(sqlite3_column_int(s, 0) == id);
    assert(sqlite3_column_int(s, 1) == group_of(id));
    assert(sqlite3_column_int(s, 2) == key);
    assert(sqlite3_column_int(s, 3) == value);
    assert(strcmp(body, (const char *)sqlite3_column_text(s, 4)) == 0);
}

static void plan(const char *query) {
    sqlite3_stmt *s = prepare(query);
    assert(sqlite3_step(s) == SQLITE_ROW);
    assert(strstr((const char *)sqlite3_column_text(s, 3), "by_key"));
    assert(sqlite3_step(s) == SQLITE_DONE);
    sqlite3_finalize(s);
}

static void filtered_updates(int n) {
    int match_id = n / 4, reject_id = n / 2, miss_id = n + 1;
    int low = n * 3 / 4, high = low + RANGE_ROWS - 1;
    const struct {
        const char *label;
        int id, group, affected;
    } exact[] = {
        {"update_id_match", match_id, group_of(match_id), 1},
        {"update_id_reject", reject_id, (group_of(reject_id) + 1) % groups, 0},
        {"update_id_miss", miss_id, distribution == CYCLIC ? group_of(miss_id) : group_of(1), 0}
    };
    sqlite3_stmt *s = prepare("UPDATE items SET value=2,revision=1 WHERE grp=? AND id=?");
    for (size_t i = 0; i < sizeof exact / sizeof exact[0]; ++i) {
        traffic(NULL);
        uint64_t start = stamp();
        sql("BEGIN IMMEDIATE");
        assert(sqlite3_bind_int(s, 1, exact[i].group) == SQLITE_OK);
        assert(sqlite3_bind_int(s, 2, exact[i].id) == SQLITE_OK);
        stepped(s);
        assert(sqlite3_changes(db) == exact[i].affected);
        sql("COMMIT");
        samples[0] = stamp() - start;
        report(exact[i].label, 1);
        traffic(exact[i].label);
    }
    sqlite3_finalize(s);

    s = prepare("UPDATE items SET value=3,revision=2 WHERE id BETWEEN ? AND ?");
    traffic(NULL);
    uint64_t start = stamp();
    sql("BEGIN IMMEDIATE");
    assert(sqlite3_bind_int(s, 1, low) == SQLITE_OK);
    assert(sqlite3_bind_int(s, 2, high) == SQLITE_OK);
    stepped(s);
    assert(sqlite3_changes(db) == RANGE_ROWS);
    sql("COMMIT");
    samples[0] = stamp() - start;
    report("update_id_range", 1);
    traffic("update_id_range");
    sqlite3_finalize(s);

    s = prepare("UPDATE items SET value=4,revision=? WHERE id=?");
    traffic(NULL);
    for (int i = 0; i < SINGLE_EDITS; ++i) {
        int id = 1 + i * n / SINGLE_EDITS;
        assert(id != match_id && id != reject_id && (id < low - 1 || id > high + 1));
        start = stamp();
        assert(sqlite3_bind_int(s, 1, 3 + i) == SQLITE_OK);
        assert(sqlite3_bind_int(s, 2, id) == SQLITE_OK);
        stepped(s);
        assert(sqlite3_changes(db) == 1);
        samples[i] = stamp() - start;
    }
    report("update_single", SINGLE_EDITS);
    traffic("update_single");
    sqlite3_finalize(s);
}

int main(int argc, char **argv) {
    assert(argc == 4 || argc == 5 || argc == 8);
    int filtered = argc >= 5 && strcmp(argv[4], "--filtered") == 0;
    assert(argc == 4 || filtered || strcmp(argv[4], "--regular") == 0);
    char *end;
    long parsed = strtol(argv[3], &end, 10);
    assert(*end == '\0' && parsed >= 1280 && parsed <= 10000000);
    int n = (int)parsed;
    int scalar = strcmp(argv[2], "scalar") == 0;
    int compound = strcmp(argv[2], "compound") == 0;
    int extra_index = 0;
    if (argc == 8) {
        parsed = strtol(argv[5], &end, 10);
        assert(*end == '\0' && parsed >= 2 && parsed <= 4096);
        groups = (int)parsed;
        if (strcmp(argv[6], "grouped") == 0) distribution = GROUPED;
        else if (strcmp(argv[6], "random") == 0) distribution = RANDOM;
        else if (strcmp(argv[6], "skewed") == 0) distribution = SKEWED;
        else assert(strcmp(argv[6], "cyclic") == 0);
        extra_index = strcmp(argv[7], "--extra-index") == 0;
        assert(extra_index ? compound : strcmp(argv[7], "--single-index") == 0);
    }
    group_size = n / groups;
    large_groups = n % groups;
    if (getenv("LP_MEASURE_WRITES")) install_meter();
    sqlite3_hard_heap_limit64(256*1024);
    assert(sqlite3_open(argv[1], &db) == SQLITE_OK);
    sql("PRAGMA page_size=4096; PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-64");
    sql(filtered ? "CREATE TABLE items(id INTEGER PRIMARY KEY,grp INTEGER,stamp INTEGER,value INTEGER,body TEXT,"
                   "revision INTEGER NOT NULL DEFAULT 0)"
                 : "CREATE TABLE items(id INTEGER PRIMARY KEY,grp INTEGER,stamp INTEGER,value INTEGER,body TEXT)");
    if (scalar) sql("CREATE INDEX by_key ON items(stamp)");
    if (compound) sql("CREATE INDEX by_key ON items(grp,stamp)");
    if (extra_index) sql("CREATE INDEX by_stamp ON items(stamp)");

    sqlite3_stmt *s = prepare("INSERT INTO items(id,grp,stamp,value,body) VALUES(?,?,?,0,?)");
    traffic(NULL);
    uint64_t start = stamp();
    sql("BEGIN IMMEDIATE");
    for (int id = 1; id <= n; ++id) {
        char body[32];
        snprintf(body, sizeof body, "%08d-message", id);
        sqlite3_bind_int(s, 1, id);
        sqlite3_bind_int(s, 2, group_of(id));
        sqlite3_bind_int(s, 3, id);
        sqlite3_bind_text(s, 4, body, -1, SQLITE_TRANSIENT);
        stepped(s);
    }
    sql("COMMIT");
    samples[0] = stamp() - start;
    report("insert", 1);
    traffic("insert");
    sqlite3_finalize(s);

    if (scalar || compound) {
        if (scalar) {
            plan("EXPLAIN QUERY PLAN SELECT id,grp,stamp,value,body FROM items WHERE stamp=? LIMIT 1");
            s = prepare("SELECT id,grp,stamp,value,body FROM items WHERE stamp=? LIMIT 1");
        } else {
            plan("EXPLAIN QUERY PLAN SELECT id,grp,stamp,value,body FROM items WHERE grp=? ORDER BY stamp DESC LIMIT 20");
            s = prepare("SELECT id,grp,stamp,value,body FROM items WHERE grp=? ORDER BY stamp DESC LIMIT 20");
        }
        Latest *latest = compound ? latest_windows(n) : NULL;
        int queries = scalar ? 3000 : 600;
        int step = groups % 17 ? 17 : 1;
        for (int i = 1; i <= queries; ++i) {
            /* Include group zero even when the sample is shorter than a full rotation. */
            int target = scalar ? 1 + (i * 7919) % n : ((i - (groups > queries)) * step) % groups;
            int count = scalar ? 1 : latest[target].count;
            start = stamp();
            sqlite3_bind_int(s, 1, target);
            for (int j = 0; j < count; ++j) {
                assert(sqlite3_step(s) == SQLITE_ROW);
                int id = scalar ? target : latest[target].ids[j];
                row(s, id, id, 0);
            }
            assert(sqlite3_step(s) == SQLITE_DONE);
            assert(sqlite3_reset(s) == SQLITE_OK);
            samples[i - 1] = stamp() - start;
        }
        report(scalar ? "point" : "latest20", queries);
        free(latest);
        sqlite3_finalize(s);
    }

    const char *updates[] = {"UPDATE items SET value=1 WHERE id=?",
                              "UPDATE items SET stamp=stamp+? WHERE id=?"};
    const char *labels[] = {"update_value", "update_key"};
    for (int phase = 0; phase < 2; ++phase) {
        s = prepare(updates[phase]);
        if (phase) sqlite3_bind_int(s, 1, n);
        start = stamp();
        sql("BEGIN IMMEDIATE");
        for (int id = 1; id <= n; ++id) {
            sqlite3_bind_int(s, phase + 1, id);
            stepped(s);
        }
        sql("COMMIT");
        samples[0] = stamp() - start;
        report(labels[phase], 1);
        traffic(labels[phase]);
        sqlite3_finalize(s);
    }

    if (filtered) filtered_updates(n);
    uint64_t heap = sqlite3_memory_highwater(0);
    assert(sqlite3_close(db) == SQLITE_OK);
    assert(sqlite3_open(argv[1], &db) == SQLITE_OK);
    sql("PRAGMA cache_size=-64");
    s = prepare(filtered ? "SELECT id,grp,stamp,value,body,revision FROM items ORDER BY id"
                         : "SELECT id,grp,stamp,value,body FROM items ORDER BY id");
    int single = 0, low = n * 3 / 4;
    for (int id = 1; id <= n; ++id) {
        assert(sqlite3_step(s) == SQLITE_ROW);
        int value = 1, revision = 0;
        if (filtered) {
            if (id == n / 4) {
                value = 2;
                revision = 1;
            } else if (id >= low && id < low + RANGE_ROWS) {
                value = 3;
                revision = 2;
            } else if (single < SINGLE_EDITS && id == 1 + single * n / SINGLE_EDITS) {
                value = 4;
                revision = 3 + single++;
            }
            assert(sqlite3_column_int(s, 5) == revision);
        }
        row(s, id, id + n, value);
    }
    assert(!filtered || single == SINGLE_EDITS);
    assert(sqlite3_step(s) == SQLITE_DONE);
    sqlite3_finalize(s);
    s = prepare("PRAGMA integrity_check");
    assert(sqlite3_step(s) == SQLITE_ROW);
    assert(!strcmp("ok", (const char *)sqlite3_column_text(s, 0)));
    assert(sqlite3_step(s) == SQLITE_DONE);
    sqlite3_finalize(s);
    if (underlying) {
        /* Integrity checking leaves pager memory in use. Start the timed delete with a fresh connection. */
        assert(sqlite3_close(db) == SQLITE_OK);
        assert(sqlite3_open(argv[1], &db) == SQLITE_OK);
        sql("PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-64");
        s=prepare("DELETE FROM items WHERE id=?");
        traffic(NULL);
        start=stamp();
        sql("BEGIN IMMEDIATE");
        for (int id=1;id<=n;id++) {
            sqlite3_bind_int(s,1,id);
            stepped(s);
            assert(sqlite3_changes(db)==1);
        }
        sql("COMMIT");
        samples[0]=stamp()-start;
        report("delete",1);
        traffic("delete");
        sqlite3_finalize(s);
        assert(sqlite3_close(db)==SQLITE_OK);
        assert(sqlite3_open(argv[1], &db)==SQLITE_OK);
        sql("PRAGMA cache_size=-64");
        s=prepare("SELECT count(*) FROM items");
        assert(sqlite3_step(s)==SQLITE_ROW && sqlite3_column_int(s,0)==0);
        sqlite3_finalize(s);
    }
    assert(sqlite3_close(db) == SQLITE_OK);
    memory(0, heap, 0);
    puts("PASS");
}
