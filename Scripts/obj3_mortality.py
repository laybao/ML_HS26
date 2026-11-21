import pandas as pd
import numpy as np
import statsmodels.api as sm
import statsmodels.formula.api as smf
from scipy.stats import poisson
from helpers import load_expeditions, REPORTS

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