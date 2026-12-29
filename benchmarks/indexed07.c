/* Disposable SQLite+C control for the regular-index comparison. */
#include <assert.h>
#include <sqlite3.h>
#include <stdio.h>
#include <string.h>
#include "meter.h"
#include "sqlite-traffic07.h"

static sqlite3 *db;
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

static void row(sqlite3_stmt *s, int id, int key, int value) {
    char body[32];
    snprintf(body, sizeof body, "%08d-message", id);
    assert(sqlite3_column_int(s, 0) == id);
    assert(sqlite3_column_int(s, 1) == id % 64);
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
        {"update_id_match", match_id, match_id % 64, 1},
        {"update_id_reject", reject_id, (reject_id + 1) % 64, 0},
        {"update_id_miss", miss_id, miss_id % 64, 0}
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
    assert(argc == 4 || (argc == 5 && strcmp(argv[4], "--filtered") == 0));
    int filtered = argc == 5;
    char *end;
    long parsed = strtol(argv[3], &end, 10);
    assert(*end == '\0' && parsed >= 1280 && parsed <= 10000000);
    int n = (int)parsed;
    int scalar = strcmp(argv[2], "scalar") == 0;
    int compound = strcmp(argv[2], "compound") == 0;
    if (getenv("LP_MEASURE_WRITES")) install_meter();
    sqlite3_hard_heap_limit64(256*1024);
    assert(sqlite3_open(argv[1], &db) == SQLITE_OK);
    sql("PRAGMA page_size=4096; PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-64");
    sql(filtered ? "CREATE TABLE items(id INTEGER PRIMARY KEY,grp INTEGER,stamp INTEGER,value INTEGER,body TEXT,"
                   "revision INTEGER NOT NULL DEFAULT 0)"
                 : "CREATE TABLE items(id INTEGER PRIMARY KEY,grp INTEGER,stamp INTEGER,value INTEGER,body TEXT)");
    if (scalar) sql("CREATE INDEX by_key ON items(stamp)");
    if (compound) sql("CREATE INDEX by_key ON items(grp,stamp)");

    sqlite3_stmt *s = prepare("INSERT INTO items(id,grp,stamp,value,body) VALUES(?,?,?,0,?)");
    traffic(NULL);
    uint64_t start = stamp();
    sql("BEGIN IMMEDIATE");
    for (int id = 1; id <= n; ++id) {
        char body[32];
        snprintf(body, sizeof body, "%08d-message", id);
        sqlite3_bind_int(s, 1, id);
        sqlite3_bind_int(s, 2, id % 64);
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
        int queries = scalar ? 3000 : 600;
        for (int i = 1; i <= queries; ++i) {
            int target = scalar ? 1 + (i * 7919) % n : (i * 17) % 64;
            int highest = scalar ? target : n - (n + 64 - target) % 64;
            start = stamp();
            sqlite3_bind_int(s, 1, target);
            for (int j = 0; j < (scalar ? 1 : 20); ++j) {
                assert(sqlite3_step(s) == SQLITE_ROW);
                int id = highest - j * 64;
                row(s, id, id, 0);
            }
            assert(sqlite3_step(s) == SQLITE_DONE);
            assert(sqlite3_reset(s) == SQLITE_OK);
            samples[i - 1] = stamp() - start;
        }
        report(scalar ? "point" : "latest20", queries);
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
