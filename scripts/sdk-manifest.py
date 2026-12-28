from pathlib import Path
from hashlib import sha256
import re,os
base=Path("build/sdk")
base.mkdir(parents=True,exist_ok=True)
rock=Path("lua-persist-0.3.0rc5-1.rockspec")
modules=[Path(f) for f in re.findall(r'"(persist/[^"]+.lua)"',rock.read_text())]
lm=Path("build/lmdb/libraries/liblmdb")
phone=Path(os.environ.get("PHONE_ROOT",Path.home()/"feature-phone/software"))
def write(name,root,paths):
    with (base/name).open("w") as f:
        for path in sorted(paths):
            f.write(sha256((root/path).read_bytes()).hexdigest()+"  "+str(path)+"\n")
write("sdk.sha256",Path("."),modules+[rock,Path("Makefile")]+[f for d in ("native","spec/sdk","spec/cost","spec/rc3","spec/five","scripts") for f in Path(d).rglob("*") if f.is_file() and "__pycache__" not in f.parts])
write("lmdb.sha256",Path("."),[lm/x for x in ("lmdb.h","mdb.c","midl.c","midl.h")])
write("phone-inputs.sha256",phone,[Path(p) for p in ("services/platform/protected_provider.lua","simulator/record_protection.c","simulator/vault.c","simulator/vault.h","services/platform/handset.lua","services/platform/handset_messages.lua","services/platform/handset_wallet.lua","services/platform/handset_flow.lua","services/platform/contacts.lua","third_party/sqlite/sqlite3.c","third_party/sqlite/sqlite3.h","database/prototype/phone_vfs.c","database/prototype/phone_sqlite_config.h")]+[p.relative_to(phone) for p in (phone/"third_party/lua").glob("*.[ch]")])
