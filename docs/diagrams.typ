#import "style.typ": ink, accent, pale
#set document(title: "LuaPersist 0.8.0 • Three paths through the SDK", author: "LuaPersist")
#set page(width: 780pt, height: 550pt, margin: (x: 38pt, y: 30pt), fill: rgb("#f6f8fa"))
#set text(font: "Arial", size: 11pt, fill: ink)
#set par(leading: 4.5pt, spacing: 0pt)
#show raw: set text(size: 10pt)
#let gold = rgb("#914319")
#let blue = rgb("#255f9c")
#let muted = rgb("#496179")
#let head(num, title, caption) = {
  text(10pt, fill: accent, weight: "bold", tracking: 1pt)[LUAPERSIST   /   0.8.0]
  h(1fr)
  text(10pt, fill: muted, weight: "bold")[ARCHITECTURE    #num  /  05]
  v(10pt)
  text(24pt, weight: "bold")[#title]
  v(10pt)
  text(12pt, fill: muted)[#caption]
  v(19pt)
}
#let node(title, body, color: accent, height: 77pt, dark: false) = block(
  width: 100%, height: height, radius: 6pt,
  inset: (x: 13pt, y: 10pt), fill: if dark {color} else {white},
  stroke: if dark {none} else {(left: 3pt + color)},
  align(left + horizon)[
    #text(13pt, weight: "bold", fill: if dark {white} else {color})[#title]
    #v(8pt)
    #text(10.7pt, fill: if dark {white} else {ink})[#body]
  ])
#let arrow = block(width: 100%, height: 27pt, align(center + horizon, text(size: 19pt, fill: muted)[↓]))
#let arrows(n) = grid(columns: (1fr,) * n, gutter: 12pt, ..(arrow,) * n)
#let bottom(label, msg) = {
  v(1fr)
  line(length: 100%, stroke: 0.8pt + rgb("#cbdae4"))
  v(6pt)
  text(fill: accent, weight: "bold")[#label] + h(6pt) + text(fill: muted)[#msg]
}
#head("01", "One Lua API, six storage providers", "Choose a provider when you open the database. Every collection on that handle uses the same store.")
#node("Application   /   Lua 5.4 or 5.5", [Open a database, load collections and express a read or write. A simple point lookup can skip the query planner.], color: ink, dark: true, height: 62pt)
#arrows(1)
#node("LuaPersist   /   SDK", [The SDK manages schemas, transactions and indexes. PQuery plans reads in Lua and uses the operations available on the selected provider.], height: 65pt, dark: true)
#arrows(3)
#grid(columns: (1fr, 1fr, 1fr), gutter: 12pt,
  node("Portable Lua", [Built into the full Lua package. No native module required.], height: 67pt),
  node("Native module  /  lp_native", [The host build supplies PTree and the SQLite adapter.], color: blue, height: 67pt),
  node("LMDB module  /  lp_lmdb", [The optional host adapter links to the LMDB library.], color: gold, height: 67pt))
#arrows(3)
#grid(columns: (1fr, 1fr, 1fr), gutter: 12pt,
  node("memory   ·   file", [Use memory for a disposable store. A file path alone selects portable snapshots.], height: 94pt),
  node("tree   ·   mapped   ·   sqlite", [Choose tree for framed PTree, mapped for memory mapping or sqlite for SQLite storage.], color: blue, height: 94pt),
  node("lmdb", [Use LMDB with a suitable map size. The host owns capacity planning and recovery.], color: gold, height: 94pt))
#bottom("Deployment", [Only tree accepts SDK compression and encryption. Plan a data transfer when switching storage formats.])
#pagebreak()
#head("02", "When can the inbox skip a primary read?", "A compact PTree example. Ask for the newest unread messages from Calgary contacts in a time window.")
#node("1    Seek the timestamp index", [Read in descending order. Each index entry carries the timestamp and ID. The cover adds unread and contactId.], color: ink, dark: true, height: 62pt)
#arrows(1)
#node("2    Test fields before fetching the body", [Check the unread flag and probe the city index for the contact. An eligible plan can test that membership with the key alone.], dark: true, height: 66pt)
#arrows(3)
#grid(columns: (1fr, 1fr, 1fr), gutter: 12pt,
  node("No match", [The message is already read or the contact fails the city test.], color: muted),
  node("Match   /   ID requested", [The index already contains everything the list needs.]),
  node("Match   /   body requested", [The index can test the filters, but the body lives in the full row.], color: blue))
#arrows(3)
#grid(columns: (1fr, 1fr, 1fr), gutter: 12pt,
  node("Skip this entry", [Zero message fetches. Continue until the page or work limit is reached.], color: muted, height: 86pt),
  node("Return the ID", [Zero message fetches. Look for covering in the plan and check primaryFetches after execution.], height: 86pt),
  node("Fetch the matching row", [One message fetch for this result. Look for deferredPrimary in the plan.], color: blue, height: 86pt))
#bottom("Trade-off", [Covered values take space. Changing a covered flag rewrites the index. Count related probes separately.])
#pagebreak()
#head("03", "Two ways to write, one transaction", "Both calls below flag messages whose contact is missing. Choose one form for each operation.")
#grid(columns: (1fr, 1fr), gutter: 12pt,
  node("Query first   /   reuse a filter", [`local q = messages:whereNot("contactId", contacts)` \ `messages:updateMany(q, {priority="review"})`], color: ink, dark: true, height: 79pt),
  node("Write first   /   build, then execute", [`messages:updateMany({priority="review"})` \ `    :whereNot("contactId", contacts):execute()`], color: blue, dark: true, height: 79pt))
#arrows(2)
#node("Evaluate the filter in the writer", [Walk messages in primary-key order. A probe sees earlier staged contact changes in the transaction. A relationship cannot depend on the destination being modified.], dark: true, height: 70pt)
#arrows(1)
#node("Stage records and maintain affected indexes", [Each matching message can change once. A patch that changes nothing contributes zero to the count.], height: 59pt)
#arrows(2)
#grid(columns: (1fr, 1fr), gutter: 12pt,
  node("Success   /   commit", [An independent call commits the batch. Inside a transaction, the outer owner decides when to commit.], height: 83pt),
  node("Failure   /   roll back", [If the visit budget is exceeded or a callback raises an uncaught error, the atomic batch cannot commit partially.], color: gold, height: 83pt))
#bottom("Guardrail", [A write builder waits for execute(). An unfiltered deleteMany():execute() selects every record.])
#pagebreak()
#head("04", "LP Tuner   /   Why suggest an index?", "An in-memory example from the tuner guide. Five messages are stored without an index on unread.")
#node("Observe three executions of the same filter", [Ask for unread messages three times. Each traversal examines all five rows and returns two. The tuner groups these calls by the structure of the query.], color: ink, dark: true, height: 72pt)
#arrows(3)
#grid(columns: (1fr, 1fr, 1fr), gutter: 12pt,
  node("15   /   visited", [5 candidates × 3 calls. This counts logical work, independent of disk reads.], color: blue, height: 80pt),
  node("6   /   returned", [2 results × 3 calls. Rows delivered to the caller may repeat across calls.], height: 80pt),
  node("9   /   discarded", [15 visits minus 6 results. An index might avoid that work.], color: gold, height: 80pt))
#arrows(3)
#node("Combine query evidence with committed writes", [The five inserts also reached the tuner. An index on unread would need maintenance as messages arrive or their flags change. Calls and write counts alone cannot predict that cost.], height: 76pt)
#arrows(1)
#node("Candidate   /   messages.unread   /   needs replay", [The threshold of three calls has been met. Inspect the candidate with profile:recommend(). The schema stays unchanged.], dark: true, height: 70pt)
#bottom("Scope", [Snapshots contain names and counters. Predicate values, row bodies, record IDs and page tokens stay out.])
#pagebreak()
#head("05", "LP Tuner   /   Is the index worth writing?", "Worked example with illustrative inputs. Project both arms over the same window of 100 reads and 20 writes.")
#grid(columns: (1fr, 1fr), gutter: 12pt,
  node("Read CPU   /   10 samples", [The baseline took 5,000 ns. The indexed variant took 2,000 ns. Save 300 ns per read.], color: ink, dark: true, height: 76pt),
  node("Write traffic   /   5 samples", [The baseline wrote 4,096 bytes. The indexed variant wrote 5,120 bytes. Add 1,024 bytes per five writes.], color: blue, dark: true, height: 76pt))
#arrows(2)
#grid(columns: (1fr, 1fr), gutter: 12pt,
  node("30,000 ns saved", [100 reads × 300 ns. Measure CPU separately from elapsed latency.], height: 68pt),
  node("4,096 extra bytes", [20 writes ÷ 5 samples × 1,024 bytes. Measure the initial index build separately.], color: blue, height: 68pt))
#arrows(2)
#node("Score   /   30,000 − (4,096 × 2) = 21,808 ns", [The example policy values an extra byte at 2 ns. The write cap still applies even with a positive score.], dark: true, height: 64pt)
#arrows(3)
#grid(columns: (1fr, 1fr, 1fr), gutter: 12pt,
  node("over write budget", [At a 2,048-byte cap, the index exceeds the budget.], color: gold, height: 79pt),
  node("recommend", [At an 8,192-byte cap and 2 ns per byte, the score is positive.], height: 79pt),
  node("insufficient gain", [Keep the 8,192-byte cap but charge 8 ns per byte. The score drops to −2,768 ns.], color: muted, height: 79pt))
#bottom("Next step", [Verify the chosen index on a disposable copy. The tuner never builds or activates an index.])
