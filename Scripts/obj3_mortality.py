import pandas as pd
import numpy as np
import statsmodels.api as sm
import statsmodels.formula.api as smf
import matplotlib.pyplot as plt
pd.set_option("display.max_columns", None)
pd.set_option("display.width", 200)
from scipy.stats import poisson
from helpers import load_expeditions, REPORTS
from patsy import build_design_matrices

OUT = REPORTS / "obj3"
OUT.mkdir(exist_ok=True)

# =====================================================================
# Step 1: Reshape to long format (two rows per expedition)
# =====================================================================
exp = load_expeditions()
exp3 = exp[exp["obj3"]].copy()          # expeditions eligible for Objective 3

# Expedition-level variables kept on both rows
id_cols = ["expid_year", "peakid", "year", "decade", "season", "host",
           "peak_group", "heightm", "team_size", "agency_group",
           "smtmembers", "smthired"]

# One table for members, one for hired staff
members = exp3[id_cols].assign(group="Member",
                               deaths=exp3["deaths_member"],
                               at_risk=exp3["at_risk_member"])
hired = exp3[id_cols].assign(group="Hired staff",
                             deaths=exp3["deaths_hired"],
                             at_risk=exp3["at_risk_hired"])

# Stack them and drop rows with nobody at risk (no rate can be computed)
mort = pd.concat([members, hired], ignore_index=True)
mort = mort[mort["at_risk"].notna() & (mort["at_risk"] > 0)].copy()
mort["group"] = pd.Categorical(mort["group"],
                               categories=["Member", "Hired staff"])

print("Rows in long format:", len(mort))   # expected: 19660
print(mort["group"].value_counts())        # expected: 11781 / 7879

# =====================================================================
# Step 2: Descriptive table by decade and group (protocol 5.2)
# =====================================================================
desc = (mort.groupby(["decade", "group"], observed=True)
            .agg(expeditions=("expid_year", "nunique"),
                 persons=("at_risk", "sum"),
                 deaths=("deaths", "sum"))
            .reset_index())
desc["rate_per_100"] = (100 * desc["deaths"] / desc["persons"]).round(2)

# Wide view: one row per decade, columns per group
table = desc.pivot(index="decade", columns="group",
                   values=["persons", "deaths", "rate_per_100"])
print(table)

# Ratio of deaths to successful summits (descriptive only)
ratio = (exp3.groupby("decade")
             .agg(deaths=("deaths_member", "sum"),
                  deaths_h=("deaths_hired", "sum"),
                  summits_m=("smtmembers", "sum"),
                  summits_h=("smthired", "sum")))
ratio["deaths_total"] = ratio["deaths"] + ratio["deaths_h"]
ratio["summits_total"] = ratio["summits_m"] + ratio["summits_h"]
ratio["deaths_per_100_summits"] = (100 * ratio["deaths_total"]
                                   / ratio["summits_total"]).round(2)
print(ratio[["deaths_total", "summits_total", "deaths_per_100_summits"]])

# Save tables for the report
desc.to_csv(OUT / "obj3_rates_by_decade.csv", index=False)
ratio.to_csv(OUT / "obj3_deaths_per_summit_by_decade.csv")

# =====================================================================
# Step 3: Analysis sample and covariates
# =====================================================================
# Start in 1950: before that there are only 63 expeditions and the
# rates jump wildly, which would make the spline unstable at the edge.
m3 = mort[mort["year"] >= 1950].copy()
m3["log_at_risk"] = np.log(m3["at_risk"])     # offset: turns counts into rates
for c in ["season", "host", "peak_group"]:
    m3[c] = m3[c].cat.remove_unused_categories()

covars = ["season", "host", "peak_group", "team_size"]
print("Missing values:\n", m3[covars].isna().sum())
m3 = m3.dropna(subset=covars).reset_index(drop=True)
print("Rows used:", len(m3), "| deaths:", m3["deaths"].sum())   # expected: 19557 | 1143

# =====================================================================
# Step 4: Poisson GLM with a natural spline for year and a
#         group x year interaction (one curve per group)
# Step 5: standard errors clustered by expedition
# =====================================================================
clusters = pd.factorize(m3["expid_year"])[0]           # expedition id as integer
fit_kw = dict(cov_type="cluster", cov_kwds={"groups": clusters})

# cr(..., constraints="center") = natural cubic spline, centred so that it
# is not collinear with the intercept
f_crude = 'deaths ~ C(group) * cr(year, df=4, constraints="center")'
f_adj = (f_crude
         + " + C(season) + C(host) + C(peak_group, Treatment('EVER'))"
         + " + team_size")

m_crude = smf.glm(f_crude, data=m3, family=sm.families.Poisson(),
                  offset=m3["log_at_risk"]).fit(**fit_kw)
m_adj = smf.glm(f_adj, data=m3, family=sm.families.Poisson(),
                offset=m3["log_at_risk"]).fit(**fit_kw)
print(m_adj.summary())

# Rate ratios for the covariates (spline terms are not interpretable alone)
ci = m_adj.conf_int()
rr = pd.DataFrame({"RR": np.exp(m_adj.params),
                   "lower": np.exp(ci[0]),
                   "upper": np.exp(ci[1]),
                   "p": m_adj.pvalues}).round(3)
rr = rr[~rr.index.str.contains("cr\\(year")]
print(rr)
rr.to_csv(OUT / "obj3_rate_ratios_adjusted.csv")

# =====================================================================
# Step 6: Does the trend differ between members and hired staff?
#         Joint Wald test of all group x year interaction terms
# =====================================================================
names = m_adj.model.exog_names
inter = [i for i, n in enumerate(names) if "C(group)" in n and "cr(year" in n]
R = np.zeros((len(inter), len(names)))
for row, i in enumerate(inter):
    R[row, i] = 1
print(m_adj.wald_test(R, scalar=True))

# =====================================================================
# Step 7 (first check): overdispersion and zeros
# =====================================================================
pearson_disp = (m_adj.resid_pearson ** 2).sum() / m_adj.df_resid
print("Pearson chi2 / df:", round(pearson_disp, 2))     # ~1 = fine

obs0 = (m3["deaths"] == 0).sum()
exp0 = poisson.pmf(0, m_adj.fittedvalues).sum()
print("Zeros observed:", obs0, "| expected:", round(exp0))
# =====================================================================
# Step 7: Negative binomial model (handles overdispersion)
#         alpha near 0 means the extra variance is negligible -> Poisson is enough
# =====================================================================
nb_disc = smf.negativebinomial(f_adj, data=m3, offset=m3["log_at_risk"]).fit(
    disp=0, maxiter=200)
alpha = nb_disc.params["alpha"]
print("NB alpha:", round(alpha, 3))
m_nb = smf.glm(f_adj, data=m3, family=sm.families.NegativeBinomial(alpha=alpha),
               offset=m3["log_at_risk"]).fit(**fit_kw)
print("AIC Poisson:", round(m_adj.aic, 1), "| AIC NB:", round(nb_disc.aic, 1))
print(m_nb.wald_test(R, scalar=True))
cmp = pd.DataFrame({"RR_Poisson": np.exp(m_adj.params),
                    "RR_NB": np.exp(m_nb.params)}).round(3)
print(cmp[~cmp.index.str.contains("cr\\(year|peak")])
# =====================================================================
# Step 9: Predicted death rate over calendar year, per group
#         Reference profile: Everest, spring, Nepal side, median team size
# =====================================================================
ref = dict(season="Spring", host="Nepal", peak_group="EVER",
           team_size=m3["team_size"].median())
grid = pd.DataFrame([(y, g) for g in ["Member", "Hired staff"]
                     for y in range(1950, 2026)], columns=["year", "group"])
for k, v in ref.items():
    grid[k] = v
# offset log(100) -> predicted deaths per 100 persons
pred = m_nb.get_prediction(grid, offset=np.log(np.full(len(grid), 100.0))).summary_frame()
grid[["rate", "lower", "upper"]] = pred[["mean", "mean_ci_lower", "mean_ci_upper"]].values
grid.to_csv(OUT / "obj3_predicted_rates.csv", index=False)
print(grid[grid["year"].isin([1960, 1980, 2000, 2020])]
      [["year", "group", "rate", "lower", "upper"]].round(3))

fig, ax = plt.subplots(figsize=(8, 5))
for g, col in [("Member", "#1f77b4"), ("Hired staff", "#d62728")]:
    d = grid[grid["group"] == g]
    ax.plot(d["year"], d["rate"], color=col, label=g)
    ax.fill_between(d["year"], d["lower"], d["upper"], color=col, alpha=0.2)
ax.set_xlabel("Calendar year")
ax.set_ylabel("Deaths per 100 persons")
ax.set_title("Adjusted death rate (Everest, spring, Nepal, median team size)")
ax.legend()
fig.tight_layout()
fig.savefig(OUT / "obj3_death_rate_trend.png", dpi=150)

# =====================================================================
# Step 10: Rate ratios between years and between groups
#          Contrast of two covariate profiles on the log scale -> RR + 95% CI
# =====================================================================
spec = m_nb.model.data.model_spec
V = m_nb.cov_params().values
b = m_nb.params.values


def rr_contrast(row_a, row_b):
    Xa = np.asarray(build_design_matrices([spec], row_a)[0])
    Xb = np.asarray(build_design_matrices([spec], row_b)[0])
    d = (Xa - Xb).ravel()
    est = d @ b
    se = np.sqrt(d @ V @ d)
    return np.exp([est, est - 1.96 * se, est + 1.96 * se])


def profile(year, group):
    r = pd.DataFrame({"year": [year], "group": [group]})
    for k, v in ref.items():
        r[k] = v
    return r


res = []
for g in ["Member", "Hired staff"]:
    res.append([f"{g}: 2020 vs 1990", *rr_contrast(profile(2020, g), profile(1990, g))])
    res.append([f"{g}: 2020 vs 1970", *rr_contrast(profile(2020, g), profile(1970, g))])
for y in [1970, 1990, 2020]:
    res.append([f"Hired vs Member in {y}",
                *rr_contrast(profile(y, "Hired staff"), profile(y, "Member"))])
res = pd.DataFrame(res, columns=["comparison", "RR", "lower", "upper"]).round(3)
print(res)
res.to_csv(OUT / "obj3_rate_ratio_contrasts.csv", index=False)

# =====================================================================
# Step 12: Sensitivity analysis - same model, data from 1970 onwards
#          (protocol 5.8, point 5)
# =====================================================================
m70 = m3[m3["year"] >= 1970].copy()
for c in ["season", "host", "peak_group"]:
    m70[c] = m70[c].cat.remove_unused_categories()
m70 = m70.reset_index(drop=True)
print("Rows from 1970:", len(m70), "| deaths:", m70["deaths"].sum())

# Same adjusted Poisson model, clustered by expedition
clusters70 = pd.factorize(m70["expid_year"])[0]
m_adj70 = smf.glm(f_adj, data=m70, family=sm.families.Poisson(),
                  offset=m70["log_at_risk"]).fit(
    cov_type="cluster", cov_kwds={"groups": clusters70})

# Wald test of the group x year interaction in the 1970+ model
names70 = m_adj70.model.exog_names
inter70 = [i for i, n in enumerate(names70) if "C(group)" in n and "cr(year" in n]
R70 = np.zeros((len(inter70), len(names70)))
for row_i, i in enumerate(inter70):
    R70[row_i, i] = 1
print("Wald test from 1970:", m_adj70.wald_test(R70, scalar=True))


def rr_contrast_model(model, row_a, row_b):
    """Rate ratio (with 95% CI) between two covariate profiles for any fitted model."""
    spec_m = model.model.data.model_spec
    Xa = np.asarray(build_design_matrices([spec_m], row_a)[0])
    Xb = np.asarray(build_design_matrices([spec_m], row_b)[0])
    d = (Xa - Xb).ravel()
    est = d @ model.params.values
    se = np.sqrt(d @ model.cov_params().values @ d)
    return np.exp([est, est - 1.96 * se, est + 1.96 * se])


# Same contrasts in the main model (from 1950) and in the 1970+ model
comparisons = [
    ("Member: 2020 vs 1990", (2020, "Member"), (1990, "Member")),
    ("Member: 2020 vs 1970", (2020, "Member"), (1970, "Member")),
    ("Hired staff: 2020 vs 1990", (2020, "Hired staff"), (1990, "Hired staff")),
    ("Hired staff: 2020 vs 1970", (2020, "Hired staff"), (1970, "Hired staff")),
    ("Hired vs Member in 1990", (1990, "Hired staff"), (1990, "Member")),
    ("Hired vs Member in 2020", (2020, "Hired staff"), (2020, "Member")),
]
rows = []
for label, a, b_ in comparisons:
    main = rr_contrast_model(m_adj, profile(*a), profile(*b_))
    sens = rr_contrast_model(m_adj70, profile(*a), profile(*b_))
    rows.append([label, *main, *sens])
sens_tab = pd.DataFrame(rows, columns=["comparison",
                                       "RR_1950", "lower_1950", "upper_1950",
                                       "RR_1970", "lower_1970", "upper_1970"]).round(3)
print(sens_tab)
sens_tab.to_csv(OUT / "obj3_sensitivity_from_1970.csv", index=False)

# Curves: main model (solid) vs 1970+ model (dashed)
grid70 = grid[grid["year"] >= 1970].copy()
pred70 = m_adj70.get_prediction(
    grid70, offset=np.log(np.full(len(grid70), 100.0))).summary_frame()
grid70["rate_1970"] = pred70["mean"].values

fig, ax = plt.subplots(figsize=(8, 5))
for g, col in [("Member", "#1f77b4"), ("Hired staff", "#d62728")]:
    d = grid70[grid70["group"] == g]
    ax.plot(d["year"], d["rate"], color=col, label=f"{g} (data from 1950)")
    ax.plot(d["year"], d["rate_1970"], color=col, linestyle="--",
            label=f"{g} (data from 1970)")
ax.set_xlabel("Calendar year")
ax.set_ylabel("Deaths per 100 persons")
ax.set_title("Sensitivity analysis: model fitted on data from 1970")
ax.legend()
fig.tight_layout()
fig.savefig(OUT / "obj3_sensitivity_from_1970.png", dpi=150)