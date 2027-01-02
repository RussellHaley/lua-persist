"""Supplement the matched driver with the separate insertMany API, preserving 25-row commits."""
import bench,argparse
from pathlib import Path
original=bench.driver
def many(test):
    src=original(test)
    if test=='insert':
        anchor='                local function write()\n'
        assert src.count(anchor)==1
        src=src.replace(anchor,anchor+'''                    if phase==1 and count==100 then
                        return messages:insertMany(batch,function(j,row)
                            local k=ids[first+j-1]
                            row.id,row.stamp,row.peer,row.read,row.body=k,k,k%nc,false,bodies[k%64]
                        end)
                    end
''')
    return src
if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--host',type=Path,required=True)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--match',action='store_true')
    parser.set_defaults(versions=['release','before','candidate'],sizes=['base'],tests=['insert'],rounds=6,seed=177)
    bench.driver=many
    bench.run(parser.parse_args())
