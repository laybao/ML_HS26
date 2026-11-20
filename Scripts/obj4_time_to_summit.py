from helpers import load_expeditions, REPORTS

# ---- Load data ----
exp = load_expeditions()
print(exp.shape)                              # expected: (11854, 56)
print(exp["obj3"].sum(), exp["obj4"].sum())   # expected: 11820 5557

# ---- Folder for results ----
OUT = REPORTS / "obj4"
OUT.mkdir(exist_ok=True)