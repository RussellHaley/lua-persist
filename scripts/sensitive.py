"""Isolated host qualification. Run from SDK root after scripts/native.sh and LZ4 setup."""
import csv, os, platform, shutil, subprocess as sp, sys, tempfile
from pathlib import Path

out = Path("build/sensitive")
out.mkdir(parents=True, exist_ok=True)
phone = Path(os.environ.get("PHONE_ROOT", Path.home()/"feature-phone/software"))
lua = Path(os.environ.get("LUA_SRC", phone/"third_party/lua"))
for pattern in ("*.c", "*.h"):
    for source in lua.glob(pattern):
        shutil.copy(source, out)
gc = out/"lgc.c"
source = gc.read_text()
for fn in ("luaC_step", "luaC_fullgc"):
    start = source.index("{", source.index("void "+fn+" ("))+1
    end = source.index("\n}", start)
    assert "return;" not in source[start:end]
    source = source[:start]+"\n  gc_enter();"+source[start:end]+"\n  gc_leave();"+source[end:]
gc.write_text("extern void gc_enter(void), gc_leave(void);\n"+source)
root = Path("spec/memguard")
with (out/"trusted.inc").open("w") as header:
    code = "local modules={}\n"
    for name in "init codec observe journal query failure policy access packed counts query/planner query/executor query/pagination providers/native".split():
        module = "persist" if name=="init" else "persist."+name.replace("/", ".")
        code += f'modules["{module}"]=function(...)\n'+Path(f"persist/{name}.lua").read_text()+"\nend\n"
    code += (root/"session.lua").read_text()
    header.write("static const unsigned char trusted[]={\n")
    encoded = code.encode()
    for i in range(0,len(encoded),32):
        header.write(",".join(map(str,encoded[i:i+32]))+",\n")
    header.write("};\n")
(out/"tree.c").write_text(Path("native/tree.c").read_text()+"\n"+Path("spec/ram32/probe.inc").read_text())
lz = Path("build/study/deps/lz4/lib")
def prefix(name):
    return sp.check_output(["brew","--prefix",name],text=True).strip()
ssl, zstd = prefix("openssl@3"), prefix("zstd")
profile = sys.argv[1:]==["profile"]
flags = ["-O2"] if profile else ["-O1","-g","-fsanitize=address,undefined","-fno-omit-frame-pointer"]
cmd = ["cc",*flags,"-DMAKE_LIB","-DLP_INTERNAL_RAM32","-DLP_RAM32_HOST_TEST","-DLP_FRAMES",
       "-DLP_HOST_TRANSFORMS","-DLZ4_MEMORY_USAGE=12","-I"+str(out),"-Inative","-I"+str(lz),
       "-I"+str(phone/"third_party/sqlite"),"-I"+ssl+"/include","-I"+zstd+"/include",
       root/"sensitive.c",out/"onelua.c",out/"tree.c",lz/"lz4.c","build/sql-kv.o","build/sql-vfs.o",
       "-L"+ssl+"/lib","-L"+zstd+"/lib","-lcrypto","-lzstd","-o",out/"probe"]
sp.run(cmd,check=True)
os.environ["UBSAN_OPTIONS"]="halt_on_error=1"
with tempfile.TemporaryDirectory(dir=out) as tmp:
    if not profile:
        sp.run([out/"probe",tmp+"/check"],check=True)
    else:
        (out/"environment.txt").write_text(platform.platform()+"\n"+" ".join(map(str,cmd))+"\n"+
            sp.check_output(["cc","--version"],text=True)+sp.check_output(["git","rev-parse","HEAD"],text=True))
        arms = ["heap-inc","arena-gen","arena-inc","heap-gen"]
        with (out/"trials.csv").open("w") as file:
            writer=csv.writer(file,lineterminator="\n")
            writer.writerow("trial arm open_us work_us close_us peak live retained scans steps p50_ns p95_ns p99_ns max_ns rss".split())
            for trial in range(8):
                for arm in arms:
                    data=sp.check_output([out/"probe",tmp+f"/db{trial}{arm}",arm],text=True)
                    writer.writerow([trial,arm,*data.split()])
                    file.flush()
                arms=arms[1:]+arms[:1]
