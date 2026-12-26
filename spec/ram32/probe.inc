/* Test-only inspection restricted to our synthetic pool. */
int ram_matches(int area) {
    const unsigned char *start=(const unsigned char *)&pool;
    size_t first=area?sizeof(Tree):0, end=area?sizeof pool:sizeof(Tree);
    int found=0;
    for (size_t i=first;i+16<=end;i++)
        if (!memcmp(start+i,"unique-TEST-1234",16)) found++;
    return found;
}
int ram_empty(void) {
    const unsigned char *p=(const unsigned char *)&pool;
    for (size_t i=0;i<sizeof pool;i++) if (p[i]) return 0;
    return 1;
}
