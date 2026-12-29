# Change log

Changes to the data cleaning, the analysis data sets and the study protocol made after protocol version 1.0 (10 November 2026). Each entry links to the pull request that made the change. Newest entries come first.

---

## 2026-12-29 — Descriptive analysis, Objective 1, final report draft, and protocol version 1.2

**Pull requests:** [#7](https://github.com/laybao/ML_HS26/pull/7) (analyses, results and protocol sections 5.4 and 6), [#8](https://github.com/laybao/ML_HS26/pull/8) (protocol 4.4 and 5.8, change log, print style)

### What changed

**New analyses (R)**

1. **Descriptive analysis:** `Scripts/01_descriptive.R` and `.qmd`, results in `Reports/descriptive/`. It describes the predictors of all objectives, missing values, the training and validation sets, and collinearity.
2. **Objective 1:** `Scripts/02_obj1_summit_success.R` and `.qmd`, results in `Reports/obj1/`.
3. **Final report draft:** `Scripts/final_report.qmd`, output in `Reports/final_report.html`. Chapters 4 to 6 are reserved for Objectives 2 to 4. `Scripts/report_print.css` sets the print layout, which is used to check the 30-page limit.

**Protocol (version 1.2, `documents/himalayan_project_protocol.md`)**

4. **Team size in Objective 1 (4.4, Table 1):** split into team members without hired staff (`totmembers`) and hired staff (`tothired`). The other objectives still use `team_size`.
5. **Oxygen use in Objective 1 (4.4, Table 1):** added as a predictor, in four groups: not used while climbing or sleeping, sleeping only, climbing only, sleeping and climbing. Version 1.1 did not use it. Because oxygen use is only known during the expedition, the GLM and the GAM are also fitted without it (5.8).
6. **SVM (5.4):** a linear kernel is fitted first, then a radial kernel. Both are tuned on random samples of 10,000 training climbers.
7. **Neural network (5.4):** one hidden layer; the number of hidden units and the weight decay are tuned.
8. **GAM (5.4):** smooth terms with about 1 degree of freedom are refitted as linear terms.
9. **Classification (5.4):** the cutoff is 0.5 (SVM: decision score of 0) instead of a cutoff chosen in the training set. A confusion matrix is reported for each model.
10. **Calibration and the Brier score (5.4)** are removed (new limitation 15).
11. **Clustering by expedition (5.8):** clustered standard errors and a bootstrap by expedition replace the refit with a random intercept.

The analysis data sets and `data_clean.R` are unchanged.

### What each objective needs to adapt

- **Objectives 2, 3 and 4:** run the analysis with the current data (1950–2025). Save figures (`.png`), tables (`.csv`) and your HTML report in `Reports/obj2`, `Reports/obj3` or `Reports/obj4`. At most 5 pages per objective in the final report.

---

## 2026-12-22 — Study period from 1950, members only for Objectives 1–2, and protocol version 1.1

**Pull request:** [#4](https://github.com/laybao/ML_HS26/pull/4)

### What changed

**Data cleaning (`Scripts/data_clean.R`)**

1. **Study period 1950–2025.** Expeditions before 1950 are excluded from all objectives (`filter(year >= 1950, year <= 2025)`). There are only 66 of them, and their records are less complete.
2. **Hired staff excluded from the climber data (Objectives 1 and 2).** `climbers` now holds expedition members only (`filter(!hired)`). The registry records hired staff mainly when they summited, died or were otherwise noted, so their recorded summit rate (73%, against 34% for members) is not representative. Hired staff remain in Objectives 3 and 4 through the expedition-level counts, which are still built from all climber records.
   - `role` now has two levels: Member and Leader. `climber_type` is constant and must not be used.
3. **New split.** The training/validation split and the cross-validation folds are drawn from the expeditions in `climbers`, so every `set` and `fold` value has changed. The grouping rules (nationality, expedition nationality, peak, agency) were rebuilt from the new training set.

| | Before | After |
|---|---|---|
| Expeditions in the study population | 11,854 | 11,788 |
| Climber records, Objectives 1–2 | 94,871 | 72,566 |
| Objective 3 expeditions (`obj3`) | 11,821 | 11,758 |
| Objective 4 expeditions (`obj4`) | 5,555 | 5,544 |

**Protocol (version 1.1, `documents/himalayan_project_protocol.md`)**

4. **Logistic regression:** LASSO/elastic net is replaced by the method taught in the course: a full `glm(..., family = "binomial")`, then backward elimination with `drop1(test = "Chisq")` (remove the predictor with the largest p-value while p ≥ 0.05). The reduced model is kept if its cross-validated AUC is within 0.01 of the full model's (protocol 5.4.2).
5. **Candidate predictors (Table 1, protocol 4.4):** one table listing each candidate, its variable name and the objectives it is suggested for. Each analyst may add or remove candidates for their objective, but must write down the final set and the reasons **before** fitting the outcome models. Not suggested: organising agency, peak (`peak_group`), number of hired staff together with team size, oxygen use (actual, not planned use), and route (sensitivity analysis only). Peak height enters per 1,000 m.
6. **Objective 1 simplified:** all four models use the same climbers (complete cases on the chosen predictors) and the same folds. No Platt scaling (the SVM's decision scores are used for AUC). One table of the four AUCs with 95% CIs replaces the Holm-adjusted pairwise tests. Decision curve analysis is removed.
7. **Objective 2:** groups are age and sex only (no member vs hired staff comparison).
8. **Sensitivity analyses:** the hired-staff analysis is removed; a route analysis is added for Objectives 1 and 4 (protocol 5.8).

### What each objective needs to adapt

**Everyone**
- Pull this branch and rerun `Scripts/data_clean.R` (or use the `.rds` files in this PR). Do not reuse any `set`, `fold` or grouping levels from earlier runs.
- Read protocol 4.4 (Table 1) and write down your final predictor set, with reasons, before fitting your outcome models.

**Objective 1 (prediction)**
- Use `climbers.rds` with the new `set` and `fold` columns.
- Remove climbers with missing values in the chosen predictors once, after loading, so that all four models use the same rows. Report the number removed in each set.
- GLM: fit the full model, then backward elimination with `drop1(test = "Chisq")` (protocol 5.4.2).
- Enter peak height as `heightm / 1000`.
- Report one AUC table (with DeLong 95% CIs) for the four models; no Platt scaling, pairwise Holm tests or decision curves.

**Objective 2 (trends in summit success)**
- Use `climbers.rds` (members only, from 1950).
- Fit group-specific trends by age group and by sex only.
- Adjust for the Objective 2 candidates in Table 1.

**Objective 3 (mortality)**
- Rerun `Scripts/obj3_mortality.py` with the new `expeditions.rds`. The script's own `year >= 1950` filter is now redundant (harmless; can be removed).
- `peak_group` is no longer a suggested candidate. Either replace it with `heightm / 1000`, or keep it and give the reason in the script and report.
- Members vs hired staff is unchanged; check that the expedition count is 11,758.
- Regenerate all files in `Reports/obj3/`.
- The open items from the 2026-12-15 entry still apply (Poisson used consistently, Cameron–Trivedi test, quasi-Poisson and zero-inflation checks, comparison with Objective 2).

**Objective 4 (time to summit)**
- Rerun `Scripts/obj4_time_to_summit.py`; the 11 pre-1950 expeditions drop out (5,555 → 5,544).
- `peak_group` and `agency_group` are no longer suggested candidates. Either drop them (the model already has `height_km`), or keep them and give the reason. Note that `peak_group` and `height_km` overlap.
- Keep route (`stdrte`, `comrte`) in the sensitivity analysis only, as now.
- Regenerate all files in `Reports/obj4/`.

---

## 2026-12-15 — Data-cleaning fixes agreed in the review of Objectives 3 and 4

**Pull request:** [#3](https://github.com/laybao/ML_HS26/pull/3) (fixes in `Scripts/data_clean.R`)
**Follow-up to:** [#2](https://github.com/laybao/ML_HS26/pull/2) (Objectives 3 and 4, where these issues were found and agreed)

### What changed

1. **Base camp date errors (protocol 4.5.3).** `bcdate` is set to missing when it is more than 100 days before the summit date **and** not in the expedition's season or the month before it. New flag: `bc_date_error`.
   - Affects 4 expeditions: AMAD19355 (autumn 2019, base camp on 31 January), DHA108103, KANG17104 and EVER87401. Only the first two were in Objective 4, and they now drop out through the existing rule "base camp and summit dates recorded".
   - This replaces the 100-day cutoff in `obj4_time_to_summit.py`, so that all objectives use the same cleaned dates and the exclusions appear in `flow_of_records.csv`.
   - "End date before summit date" (`termdate < smtdate`) was **not** used as a rule. It flags 59 expeditions, most of them otherwise valid, because `termdate` is unreliable in the database.
2. **Agency.** A blank field, "None" and its variants ("Probably none", "None (…)"), and "Unknown" are merged into one level, "None recorded" (`clean_agency()`). This happens before the grouping rules are built, so Objective 1 uses the same categories. Before the change, "None" (130 expeditions) was its own level, and "Unknown" (23 expeditions) was grouped as "Other".
3. **People at risk (Objective 3).** When the recorded deaths exceed the recorded number of people in a group, `at_risk_member` or `at_risk_hired` is set to the largest of the recorded count, the number of climber records and the number of deaths. New flag: `at_risk_corrected`.
   - Affects 16 expeditions. Twelve had hired-staff deaths but `tothired` = 0. In 10 of these, the "no hired staff" flag was set even though a hired death was recorded. The largest case is EVER70101, with 6 hired deaths.
   - The `obj3` inclusion rule now uses the corrected at-risk counts.
4. **Leakage list.** `bc_date_error` and `at_risk_corrected` were added to `leakage_vars`. They are derived from dates and deaths, so they must not be used as predictors.

### Effect on the analysis data

| | Before | After |
|---|---|---|
| Objective 3 expeditions (`obj3`) | 11,820 | 11,821 |
| Hired-staff deaths in Objective 3 | 325 | 342 |
| Objective 4 expeditions (`obj4`) | 5,557 | 5,555 |
| Agency levels kept in `grouping_rules.csv` | includes "None" | "None" merged into "None recorded" |

### What each objective needs to adapt

- **Everyone:** pull and rerun `data_clean.R` before running your scripts. The `.rds` files, `flow_of_records.csv`, `grouping_rules.csv` and `missing_report.csv` have changed.
- **Objective 1 (prediction):** agency now has a single "None recorded" level, so retrain or check any encoding that uses the old levels. Do not use the two new flags as predictors.
- **Objective 2 (trends in summit success):** start in 1950, as in Objective 3, so that the two trends can be compared on one axis (Objective 3, step 11).
- **Objective 3 (mortality):**
  - Rerun with the corrected `at_risk_*` columns, and add a sensitivity analysis without the `at_risk_corrected` expeditions.
  - Use the Poisson model consistently. The predicted curves and rate-ratio contrasts (steps 9–10) currently use the negative binomial fit.
  - Add the remaining checks from protocol 5.6.2: the Cameron–Trivedi test, quasi-Poisson, and the zero-inflation decision (the missing step 8).
  - Complete step 11 (comparison with Objective 2) once the Objective 2 predictions are available.
- **Objective 4 (time to summit):**
  - Remove `MAX_DAYS` from `obj4_time_to_summit.py`, because the date errors now drop out through the cleaning script.
  - Check EVER18151, which records 0 days to the summit of Everest.
  - Fit the generalised additive model as specified in the protocol (penalised splines, REML), for example with `mgcv::gam` in R.
  - Add `yrs_since_first` to the model, or state why it is left out.
- **Objectives 3 and 4:** the multiple-imputation sensitivity analysis (protocol 5.8, point 1) is still open.
