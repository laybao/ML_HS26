# Change log

Changes to the data cleaning and the analysis data sets made after the study protocol (version 1.0, 10 November 2026). Each entry links to the pull request that made the change. Newest entries come first.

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
  - Fit the generalised additive model as specified in the protocol (penalised splines, REML), for example with `mgcv::gam` in R, or report the natural splines as a protocol deviation.
  - Add `yrs_since_first` to the model, or state why it is left out.
- **Objectives 3 and 4:** the multiple-imputation sensitivity analysis (protocol 5.8, point 1) is still open.

### Protocol deviations to report

- **Start year 1950 (Objectives 2–4).** The protocol defines the study period as 1905–2025, with a sensitivity analysis from 1970 onwards. The main models start in 1950 because there are only 63 expeditions before 1950 in Objective 3 and 11 in Objective 4, and the spline is unstable at the edge.
- **Base camp date rule and at-risk correction.** Both are data-quality decisions made after the protocol, and they should be described in the methods of the report.
