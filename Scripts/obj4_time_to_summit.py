import numpy as np
import pandas as pd
import matplotlib.pyplot as plt
import statsmodels.formula.api as smf
import statsmodels.api as sm
from statsmodels.stats.outliers_influence import variance_inflation_factor
from helpers import load_expeditions, REPORTS
from statsmodels.stats.anova import anova_lm
from patsy import build_design_matrices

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

# =====================================================================
# Step 5: Non-linear effects with natural regression splines (4 df)
#         (statsmodels GAM was numerically unstable for this model)
# Step 6: Linear model vs spline model (AIC and F-test)
# =====================================================================
spline_vars = ["year10", "team_size", "hired10", "age10"]


def spline_formula(spline=()):
    """Same terms as the main model; the variables in `spline` enter as natural splines."""
    terms = [f'cr({t}, df=4, constraints="center")' if t in spline else t
             for t in rhs_main]
    return "log_tts ~ " + " + ".join(terms)


# F-tests: linear vs spline, one variable at a time and all four together
# (ordinary SE; the clustered SE are used for the curves below)
lin_ols = smf.ols(build_formula(), data=tts_cc).fit()
comp = []
for label, sv in [(v, [v]) for v in spline_vars] + [("all four", spline_vars)]:
    spl_ols = smf.ols(spline_formula(sv), data=tts_cc).fit()
    a = anova_lm(lin_ols, spl_ols)
    comp.append([label, round(lin_ols.aic, 1), round(spl_ols.aic, 1),
                 round(a["F"].iloc[1], 2), a["Pr(>F)"].iloc[1],
                 round(lin_ols.rsquared_adj, 3), round(spl_ols.rsquared_adj, 3)])
comp = pd.DataFrame(comp, columns=["spline_for", "AIC_linear", "AIC_spline",
                                   "F", "p", "adjR2_linear", "adjR2_spline"])
print(comp)
comp.to_csv(OUT / "obj4_linear_vs_spline.csv", index=False)

# Spline model with clustered SE, used for the curves
m_spl = fit_lm(spline_formula(spline_vars), tts_cc)

# Reference expedition: Everest, spring, Nepal, agency "Other", medians elsewhere
ref4 = {"season": "Spring", "host": "Nepal", "peak_group": "EVER",
        "agency_group": "Other",
        "height_km": tts_cc.loc[tts_cc["peak_group"] == "EVER", "height_km"].median(),
        "year10": tts_cc["year10"].median(),
        "team_size": tts_cc["team_size"].median(),
        "hired10": tts_cc["hired10"].median(),
        "age10": tts_cc["age10"].median(),
        "female10": tts_cc["female10"].median()}


def profile_grid(var, values):
    g = pd.DataFrame({k: [v] * len(values) for k, v in ref4.items()})
    g[var] = values
    return g


labels = {"year10": "Calendar year", "team_size": "Team size (persons)",
          "hired10": "Share of hired staff (%)", "age10": "Mean age (years)"}
to_x = {"year10": lambda z: 2000 + 10 * z, "team_size": lambda z: z,
        "hired10": lambda z: 10 * z, "age10": lambda z: 10 * z}

fig, axes = plt.subplots(2, 2, figsize=(12, 8))
for ax, v in zip(axes.flat, spline_vars):
    lo_v, hi_v = tts_cc[v].quantile([0.01, 0.99])
    vals = np.linspace(lo_v, hi_v, 100)
    g = profile_grid(v, vals)
    p_spl = m_spl.get_prediction(g).summary_frame()
    p_lin = m_lm.get_prediction(g).summary_frame()
    x = to_x[v](vals)
    ax.plot(x, np.exp(p_spl["mean"]) - 1, color="#1f77b4", label="Spline (4 df)")
    ax.fill_between(x, np.exp(p_spl["mean_ci_lower"]) - 1,
                    np.exp(p_spl["mean_ci_upper"]) - 1, color="#1f77b4", alpha=0.2)
    ax.plot(x, np.exp(p_lin["mean"]) - 1, color="grey", linestyle="--", label="Linear")
    ax.set_xlabel(labels[v])
    ax.set_ylabel("Predicted days to summit")
    ax.legend()
fig.suptitle("Reference: Everest, spring, Nepal side, agency 'Other', medians elsewhere")
fig.tight_layout()
fig.savefig(OUT / "obj4_spline_curves.png", dpi=150)

# =====================================================================
# Step 7: Central figure - adjusted days to summit over calendar year
#         (spline model, reference expedition, clustered 95% CI)
# =====================================================================
yr_lo = int(np.ceil(2000 + 10 * tts_cc["year10"].quantile(0.01)))
years = np.arange(yr_lo, 2026)
g = profile_grid("year10", (years - 2000) / 10)
p = m_spl.get_prediction(g).summary_frame()
year_curve = pd.DataFrame({"year": years,
                           "days": np.exp(p["mean"]) - 1,
                           "lower": np.exp(p["mean_ci_lower"]) - 1,
                           "upper": np.exp(p["mean_ci_upper"]) - 1}).round(1)
year_curve.to_csv(OUT / "obj4_adjusted_days_by_year.csv", index=False)
print(year_curve[year_curve["year"].isin([1970, 1980, 1990, 2000, 2010, 2020])])

fig, ax = plt.subplots(figsize=(8, 5))
ax.plot(year_curve["year"], year_curve["days"], color="#1f77b4", label="Spline model")
ax.fill_between(year_curve["year"], year_curve["lower"], year_curve["upper"],
                color="#1f77b4", alpha=0.2, label="95% CI")
p_lin = m_lm.get_prediction(g).summary_frame()
ax.plot(years, np.exp(p_lin["mean"]) - 1, color="grey", linestyle="--",
        label="Linear model")
ax.set_xlabel("Calendar year")
ax.set_ylabel("Predicted days from base camp to summit")
ax.set_title("Adjusted time to summit (Everest, spring, Nepal side, median team)")
ax.legend()
fig.tight_layout()
fig.savefig(OUT / "obj4_adjusted_days_by_year.png", dpi=150)

# Percent difference in time to summit between selected years, with 95% CI
spec4 = m_spl.model.data.model_spec
V4 = m_spl.cov_params().values
b4 = m_spl.params.values


def year_change(y_a, y_b):
    Xa = np.asarray(build_design_matrices([spec4], profile_grid("year10", [(y_a - 2000) / 10]))[0])
    Xb = np.asarray(build_design_matrices([spec4], profile_grid("year10", [(y_b - 2000) / 10]))[0])
    d = (Xa - Xb).ravel()
    est = d @ b4
    se = np.sqrt(d @ V4 @ d)
    return 100 * (np.exp([est, est - 1.96 * se, est + 1.96 * se]) - 1)


pairs = [(1990, 1970), (2010, 1990), (2020, 2010), (2020, 1990), (2020, 1970)]
chg = pd.DataFrame([[f"{a} vs {b}", *year_change(a, b)] for a, b in pairs],
                   columns=["comparison", "pct_change", "lower", "upper"]).round(1)
print(chg)
chg.to_csv(OUT / "obj4_year_contrasts.csv", index=False)