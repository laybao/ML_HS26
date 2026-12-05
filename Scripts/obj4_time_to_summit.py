import numpy as np
import pandas as pd
import matplotlib.pyplot as plt
import statsmodels.formula.api as smf
import statsmodels.api as sm
from statsmodels.stats.outliers_influence import variance_inflation_factor
from helpers import load_expeditions, REPORTS

pd.set_option("display.max_columns", None)
pd.set_option("display.width", 200)

OUT = REPORTS / "obj4"
OUT.mkdir(exist_ok=True)

# =====================================================================
# Step 1: Data set and distribution of the outcome
# =====================================================================
exp = load_expeditions()
tts = exp[exp["obj4"]].copy()            # successful expeditions with valid dates
print("Expeditions for Objective 4:", len(tts))   # expected: 5557

y = tts["time_to_summit"]
print(y.describe(percentiles=[0.25, 0.5, 0.75, 0.95]).round(1))
print("Expeditions with 0 days:", (y == 0).sum())
print("Expeditions with > 100 days:", (y > 100).sum())

# Median time to summit by decade (descriptive trend)
by_decade = (tts.groupby("decade", observed=True)["time_to_summit"]
                .agg(["count", "median"]))
print(by_decade)
by_decade.to_csv(OUT / "obj4_time_by_decade.csv")

# Look at extreme values one by one: typo in a date or a real exception?
cols = [c for c in ["expid_year", "peakid", "pkname", "year", "season",
                    "bcdate", "smtdate", "time_to_summit"] if c in tts.columns]
longest = tts.sort_values("time_to_summit", ascending=False)[cols].head(10)
print(longest)
longest.to_csv(OUT / "obj4_longest_expeditions.csv", index=False)

zeros = tts.loc[y == 0, cols]
print(zeros)
zeros.to_csv(OUT / "obj4_zero_day_expeditions.csv", index=False)

# Histograms: raw scale and log(days + 1)
fig, axes = plt.subplots(1, 2, figsize=(11, 4))
axes[0].hist(y, bins=np.arange(0, y.max() + 2, 2), color="#1f77b4")
axes[0].set_xlabel("Days from base camp to summit")
axes[0].set_ylabel("Expeditions")
axes[0].set_title("Raw scale")
axes[1].hist(np.log(y + 1), bins=40, color="#1f77b4")
axes[1].set_xlabel("log(days + 1)")
axes[1].set_title("Log scale")
fig.tight_layout()
fig.savefig(OUT / "obj4_time_to_summit_distribution.png", dpi=150)

# =====================================================================
# Step 1b: Data decisions (documented in the report)
# =====================================================================
# 1) Two expeditions with > 100 days have a base camp date that does not
#    fit the season (e.g. Ama Dablam, autumn 2019, base camp on 31 Jan):
#    almost certainly date errors -> excluded, not corrected by guessing.
# 2) The 10 expeditions with 0 days are kept; the model uses log(days + 1).
#    A sensitivity check without them follows later.
# 3) Same start year as Objective 3: from 1950 (only 11 expeditions before).
MAX_DAYS = 100
START_YEAR = 1950

excluded = tts[(tts["time_to_summit"] > MAX_DAYS) | (tts["year"] < START_YEAR)]
print("Excluded expeditions:", len(excluded))     # expected: 13
excluded[cols].to_csv(OUT / "obj4_excluded_expeditions.csv", index=False)

tts = tts[(tts["time_to_summit"] <= MAX_DAYS) & (tts["year"] >= START_YEAR)].copy()
tts["log_tts"] = np.log(tts["time_to_summit"] + 1)   # outcome for the models
print("Expeditions in analysis:", len(tts))         # expected: 5544
print(tts["time_to_summit"].describe().round(1))

# =====================================================================
# Step 2: Candidate predictors (only variables known before summit day)
# =====================================================================
num_vars = ["year", "heightm", "team_size", "tothired", "prop_hired",
            "mean_age", "prop_female", "yrs_since_first"]
cat_vars = ["season", "host", "peak_group", "agency_group", "stdrte", "comrte"]

# Safety check: are all candidates in the data set?
print("Not in data:", [c for c in num_vars + cat_vars if c not in tts.columns])
num_vars = [c for c in num_vars if c in tts.columns]
cat_vars = [c for c in cat_vars if c in tts.columns]

# 1) Missing values per variable
na = tts[num_vars + cat_vars].isna().sum()
na_tab = pd.DataFrame({"missing": na, "percent": (100 * na / len(tts)).round(1)})
print(na_tab)
na_tab.to_csv(OUT / "obj4_missing_values.csv")

# 2) Size of the categories (small groups give unstable estimates)
for c in cat_vars:
    print(tts[c].value_counts(dropna=False).head(20), "\n")

# 3) Correlations between numeric predictors and with the outcome
corr = tts[num_vars + ["log_tts"]].corr().round(2)
print(corr)
corr.to_csv(OUT / "obj4_correlations.csv")

# How many expeditions remain with and without the route variables?
base_vars = ["year", "season", "host", "peak_group", "heightm", "team_size",
             "prop_hired", "agency_group", "mean_age", "prop_female"]
base_vars = [c for c in base_vars if c in tts.columns]
print("Complete cases, base model:", len(tts.dropna(subset=base_vars)))
print("Complete cases, with stdrte/comrte:",
      len(tts.dropna(subset=base_vars + ["stdrte", "comrte"])))

# =====================================================================
# Step 3: Linear model on log(days + 1), robust SE clustered by peak
# =====================================================================
tts_cc = tts.dropna(subset=base_vars).copy()
for c in ["season", "host", "peak_group", "agency_group"]:
    if isinstance(tts_cc[c].dtype, pd.CategoricalDtype):
        tts_cc[c] = tts_cc[c].cat.remove_unused_categories()

# Rescale numeric predictors so that each coefficient is easy to read
tts_cc["year10"] = (tts_cc["year"] - 2000) / 10     # per decade
tts_cc["height_km"] = tts_cc["heightm"] / 1000      # per 1000 m
tts_cc["hired10"] = tts_cc["prop_hired"] * 10       # per 10 percentage points
tts_cc["female10"] = tts_cc["prop_female"] * 10     # per 10 percentage points
tts_cc["age10"] = tts_cc["mean_age"] / 10           # per 10 years
print("Expeditions in model:", len(tts_cc))         # expected: 5536

f_lm = ("log_tts ~ year10 + C(season, Treatment('Spring'))"
        " + C(host, Treatment('Nepal')) + C(peak_group, Treatment('EVER'))"
        " + height_km + team_size + hired10 + C(agency_group, Treatment('Other')) + age10 + female10")

# Cluster by peak (345 peaks), not by peak_group (too few clusters)
peak_clusters = pd.factorize(tts_cc["peakid"])[0]
m_lm = smf.ols(f_lm, data=tts_cc).fit(cov_type="cluster",
                                      cov_kwds={"groups": peak_clusters})
print(m_lm.summary())

# Percent difference in (days + 1) per predictor, with 95% CI
ci = m_lm.conf_int()
eff = pd.DataFrame({"pct_change": 100 * (np.exp(m_lm.params) - 1),
                    "lower": 100 * (np.exp(ci[0]) - 1),
                    "upper": 100 * (np.exp(ci[1]) - 1),
                    "p": m_lm.pvalues})
eff = eff.round({"pct_change": 1, "lower": 1, "upper": 1, "p": 4})
print(eff[~eff.index.str.contains("peak_group|Intercept")])
eff.to_csv(OUT / "obj4_lm_effects.csv")
print("Adjusted R2:", round(m_lm.rsquared_adj, 3))

# =====================================================================
# Step 4: Joint tests per term and model checks
# =====================================================================
# Joint Wald test per term (e.g. all agency dummies together), cluster-robust
print(m_lm.wald_test_terms(scalar=True))

# Residual plots: residuals vs fitted, QQ plot, scale-location
fitted = m_lm.fittedvalues
resid = m_lm.resid
fig, axes = plt.subplots(1, 3, figsize=(15, 4.5))
axes[0].scatter(fitted, resid, s=4, alpha=0.3)
axes[0].axhline(0, color="red")
axes[0].set_xlabel("Fitted log(days + 1)")
axes[0].set_ylabel("Residual")
axes[0].set_title("Residuals vs fitted")
sm.qqplot(resid, line="s", ax=axes[1], markersize=2, alpha=0.3)
axes[1].set_title("Normal QQ plot")
axes[2].scatter(fitted, np.sqrt(np.abs(resid / resid.std())), s=4, alpha=0.3)
axes[2].set_xlabel("Fitted log(days + 1)")
axes[2].set_ylabel("sqrt(|standardised residual|)")
axes[2].set_title("Scale-location")
fig.tight_layout()
fig.savefig(OUT / "obj4_lm_diagnostics.png", dpi=150)

# Variance inflation factors for the numeric predictors
X = m_lm.model.exog
names = m_lm.model.exog_names
num_terms = ["year10", "height_km", "team_size", "hired10", "age10", "female10"]
vif = pd.Series({n: variance_inflation_factor(X, names.index(n)) for n in num_terms})
print("VIF:\n", vif.round(2))

# Influential expeditions (Cook's distance > 4/n)
cooks = m_lm.get_influence().cooks_distance[0]
print("Expeditions with Cook's D > 4/n:", (cooks > 4 / len(tts_cc)).sum())
top_infl = tts_cc.assign(cooks=cooks).nlargest(10, "cooks")[cols + ["cooks"]]
print(top_infl)
top_infl.to_csv(OUT / "obj4_influential_expeditions.csv", index=False)

# =====================================================================
# Step 4b: Robustness of the year trend (main result)
# =====================================================================
rhs_main = ["year10", "C(season, Treatment('Spring'))", "C(host, Treatment('Nepal'))",
            "C(peak_group, Treatment('EVER'))", "height_km", "team_size", "hired10",
            "C(agency_group, Treatment('Other'))", "age10", "female10"]


def build_formula(drop=(), add=()):
    terms = [t for t in rhs_main if t not in drop] + list(add)
    return "log_tts ~ " + " + ".join(terms)


def fit_lm(formula, data):
    """OLS with standard errors clustered by peak; drops empty categories first."""
    data = data.copy()
    for c in ["season", "host", "peak_group", "agency_group"]:
        if isinstance(data[c].dtype, pd.CategoricalDtype):
            data[c] = data[c].cat.remove_unused_categories()
    cl = pd.factorize(data["peakid"])[0]
    return smf.ols(formula, data=data).fit(cov_type="cluster", cov_kwds={"groups": cl})


variants = [
    ("Main model", build_formula(), tts_cc),
    ("Without agency", build_formula(drop=["C(agency_group, Treatment('Other'))"]), tts_cc),
    ("Without height_km", build_formula(drop=["height_km"]), tts_cc),
    ("Without 0-day expeditions", build_formula(), tts_cc[tts_cc["time_to_summit"] > 0]),
    ("Without influential (Cook's D > 4/n)", build_formula(),
     tts_cc[cooks <= 4 / len(tts_cc)]),
    ("With route variables", build_formula(add=["C(stdrte)", "C(comrte)"]),
     tts_cc.dropna(subset=["stdrte", "comrte"])),
]

rows = []
for label, f, d in variants:
    m = fit_lm(f, d)
    b = m.params["year10"]
    lo, hi = m.conf_int().loc["year10"]
    rows.append([label, int(m.nobs),
                 100 * (np.exp(b) - 1), 100 * (np.exp(lo) - 1), 100 * (np.exp(hi) - 1),
                 m.rsquared_adj])
rob = pd.DataFrame(rows, columns=["model", "n", "year10_pct", "lower", "upper", "adj_R2"])
rob = rob.round({"year10_pct": 1, "lower": 1, "upper": 1, "adj_R2": 3})
print(rob)
rob.to_csv(OUT / "obj4_robustness_year_trend.csv", index=False)