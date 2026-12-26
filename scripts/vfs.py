"""Count successful VFS writes and sync calls on the private benchmark copy."""
from pathlib import Path
import sys
src=Path(sys.argv[1]).read_text()
assert src.count("ssize_t n = pwrite(")==1
src=src.replace("#define PATH_SIZE 512", """unsigned long lp_sql_bytes, lp_sql_syncs;
#define PATH_SIZE 512""").replace("int rc = fsync(fd);","lp_sql_syncs++; int rc = fsync(fd);").replace("if (fsync(f->fd))","lp_sql_syncs++; if (fsync(f->fd))")
pos=src.index("p += n;",src.index("ssize_t n = pwrite("))
src=src[:pos]+"lp_sql_bytes += n; "+src[pos:]
Path(sys.argv[2]).write_text(src)
