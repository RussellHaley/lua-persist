-- Reuse the historical CRUD function and ID permutation. Change only the
-- number of groups. Each 100-row insert still commits 25 at a time.
crud(100,25,32,"100")
metrics()
verify()
close()
print("PASS")
