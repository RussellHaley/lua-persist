#include "tree.c"
unsigned char tree_bytes[sizeof(Tree)],dirty_bytes[sizeof(Dirty)],
  frame_bytes[sizeof(Frames)],lz_bytes[sizeof(LZ4_stream_t)],cache_group_bytes[sizeof(Block)];
