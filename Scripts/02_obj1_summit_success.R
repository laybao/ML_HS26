# ==============================================================================
# Project:    Applied Machine Learning and Predictive Modeling 1 - Group Project
# Purpose:    Objective 1 (primary): prediction of summit success (protocol 5.4)
# Input:      Analysis data/climbers.rds
# Output:     Reports/obj1/ (tables .csv, figures .png)
# Report:     Scripts/02_obj1_summit_success.qmd reads the output of this script
#
# Run time:   the cross-validation of the SVM and the neural network is slow.
#             Its results are saved in obj1_cv_tuning.rds and obj1_cv_svm.rds and
#             reused. It runs again by itself when the training data, the
#             predictors or the tuning grids change. Set RERUN_CV <- TRUE after
#             a change to the models.
# ==============================================================================

# ==== Setup ====
library(mgcv)
library(e1071)
library(nnet)
library(pROC)
library(sandwich)   # caret is also needed: caret::confusionMatrix()
library(parallel)
library(tidyr)
library(patchwork)
library(here)
here::i_am("Scripts/helpers.R")   # paths start at the project folder
source(here("Scripts", "helpers.R"))
theme_set(theme_report)

out <- output_dir("obj1")
SEED <- 3535
RERUN_CV <- FALSE

# Parallel on Mac and Linux; mclapply runs one core only on Windows
n_cores <- if (.Platform$OS.type == "windows") 1 else max(1, min(4, detectCores() - 1))
run_parallel <- function(x, f) {
  res <- mclapply(x, f, mc.cores = n_cores, mc.preschedule = FALSE)
  failed <- vapply(res, inherits, logical(1), what = "try-error")
  if (any(failed)) stop("Parallel job failed: ", res[[which(failed)[1]]])
  res
}

# ==== Step 1: Analysis data set ====
# Final predictor set for Objective 1, fixed before any model was fitted.
# It is the list suggested for Objective 1 in protocol Table 1, with two changes:
#   - team size is split into members (hired staff not counted) and hired staff
#   - oxygen use is added
predictors <- c("age", "sex", "nationality", "role", "year", "season", "host",
                "totmembers", "tothired", "oxygen", "height_km", "yrs_since_first")
continuous <- c("age", "year", "totmembers", "tothired", "height_km",
                "yrs_since_first")

# Oxygen used by the climber while climbing and while sleeping, as in
# 01_descriptive.R: change it in both scripts. The first group holds climbers who
# used no oxygen, and those who used it only for other reasons (descent, medical).
# Missing: the database does not say whether, or for what, oxygen was used.
oxygen_none <- "Not used, or not used while climbing or sleeping"
oxygen_levels <- c(oxygen_none, "Sleeping only", "Climbing only",
                   "Sleeping and climbing")
all_climbers <- load_climbers() %>%
  mutate(height_km = heightm / 1000,
         oxygen = case_when(
           mo2climb & mo2sleep ~ "Sleeping and climbing",
           mo2climb ~ "Climbing only",
           mo2sleep ~ "Sleeping only",
           mo2none | mo2descent | mo2medical ~ oxygen_none),
         oxygen = factor(oxygen, levels = oxygen_levels))
climbers <- all_climbers %>%
  filter(complete.cases(all_climbers[predictors])) %>%
  mutate(across(where(is.factor), droplevels))

flow <- all_climbers %>%
  count(set, name = "climbers") %>%
  left_join(climbers %>%
              group_by(set) %>%
              summarise(complete = n(), expeditions = n_distinct(expid_year),
                        success_percent = 100 * mean(summit_success)),
            by = "set") %>%
  left_join(all_climbers %>%
              filter(!complete.cases(all_climbers[predictors])) %>%
              group_by(set) %>%
              summarise(success_removed = 100 * mean(summit_success)), by = "set") %>%
  mutate(removed = climbers - complete, .after = climbers)
print(flow)
save_table(flow, out, "obj1_analysis_data")

train <- filter(climbers, set == "train")
valid <- filter(climbers, set == "validation")
stopifnot(!any(valid$expid_year %in% train$expid_year))

auc_of <- function(y, score) {
  as.numeric(auc(y, as.numeric(score), levels = c(0, 1), direction = "<",
                 quiet = TRUE))
}

# ==== Descriptive summary ====
# Crude summit success in the training set, before any model is fitted. Each
# variable uses all training climbers with a known value.
yes_no <- function(x) factor(x, levels = c(FALSE, TRUE), labels = c("No", "Yes"))
period_of <- function(year) {
  cut(year, c(1949, 1989, 1999, 2009, 2019, 2025),
      labels = c("1950-1989", "1990-1999", "2000-2009", "2010-2019", "2020-2025"))
}
train_all <- all_climbers %>%
  filter(set == "train") %>%
  mutate(period = period_of(year), stdrte = yes_no(stdrte), comrte = yes_no(comrte)) %>%
  droplevels()

desc_num <- c(age = "Age (years)", year = "Calendar year",
              totmembers = "Team members (without hired staff)",
              tothired = "Hired staff", heightm = "Peak height (m)",
              yrs_since_first = "Years since first ascent")
desc_cat <- c(sex = "Sex", role = "Role", season = "Season", host = "Host country",
              oxygen = "Oxygen use", nationality = "Nationality",
              period = "Calendar period", stdrte = "Standard route",
              comrte = "Commercial route")

# Continuous variables are cut at their fifths (fewer groups if many climbers
# have the same value). For hired staff the groups are set by hand, because many
# expeditions had none.
group_num <- function(v) {
  x <- train_all[[v]]
  if (v == "tothired") {
    return(cut(x, c(-1, 0, 2, 5, 10, Inf),
               labels = c("0", "1\u20132", "3\u20135", "6\u201310", "11+")))
  }
  q <- unique(unname(quantile(x, seq(0, 1, 0.2), na.rm = TRUE, type = 1)))
  cut(x, q, include.lowest = TRUE,
      labels = paste0(head(q, -1) + c(0, rep(1, length(q) - 2)), "\u2013", q[-1]))
}
success_of <- function(level, variable) {
  tibble(level = level, y = train_all$summit_success) %>%
    filter(!is.na(level)) %>%
    group_by(level) %>%
    summarise(climbers = n(), success_percent = 100 * mean(y)) %>%
    mutate(variable = variable, level = as.character(level), .before = 1)
}
success_by <- bind_rows(
  lapply(names(desc_num), function(v) success_of(group_num(v), desc_num[[v]])),
  lapply(names(desc_cat), function(v) success_of(train_all[[v]], desc_cat[[v]])))
print(success_by, n = Inf)
save_table(success_by, out, "obj1_success_by_group")

fig_num <- success_by %>%
  filter(variable %in% desc_num) %>%
  # the panel name keeps equal groups of two variables apart
  mutate(level = paste(variable, level, sep = "|"),
         level = factor(level, levels = level),
         variable = factor(variable, levels = desc_num)) %>%
  ggplot(aes(level, success_percent, group = 1)) +
  geom_line(colour = col_main, linewidth = 0.9) +
  geom_point(colour = col_main, size = 2) +
  geom_text(aes(label = sprintf("%.1f", success_percent)), vjust = -0.9, size = 2.5) +
  facet_wrap(~ variable, scales = "free_x", ncol = 3) +
  scale_x_discrete(labels = function(x) sub("\u2013", "\u2013\n", sub(".*[|]", "", x))) +
  scale_y_continuous(limits = c(0, 65)) +
  theme(axis.text = element_text(size = 6.5), strip.text = element_text(size = 9),
        axis.title = element_text(size = 9)) +
  labs(x = NULL, y = "Summit reached (%)")
save_figure(fig_num, out, "obj1_success_by_continuous", height = 3.3)

bars <- function(v, wrap = 9) {
  d <- filter(success_by, variable == desc_cat[[v]])
  d$level <- factor(d$level, levels = d$level)
  ggplot(d, aes(level, success_percent)) +
    geom_col(fill = col_main, width = 0.7) +
    geom_text(aes(label = sprintf("%.1f", success_percent)), vjust = -0.4, size = 2.5) +
    scale_x_discrete(labels = function(x) {
      scales::label_wrap(wrap)(sub("([0-9])-([0-9])", "\\1- \\2", x))
    }) +
    scale_y_continuous(limits = c(0, 105), breaks = c(0, 50, 100), expand = c(0, 0)) +
    theme(axis.text = element_text(size = 6.5, lineheight = 0.85),
          panel.grid.major.x = element_blank(), panel.grid.minor = element_blank(),
          plot.title = element_text(size = 9.5)) +
    labs(x = NULL, y = NULL, title = desc_cat[[v]])
}
save_figure((bars("sex") + bars("role") + bars("season") + bars("host") +
               plot_layout(nrow = 1, widths = c(2, 2, 4, 3))) /
              (bars("oxygen", wrap = 12) + bars("period", wrap = 5) +
                 bars("stdrte") + bars("comrte") +
                 plot_layout(nrow = 1, widths = c(6.5, 4, 2.4, 2.8))),
            out, "obj1_success_by_categorical", height = 3.4)

fig_nat <- success_by %>%
  filter(variable == desc_cat[["nationality"]]) %>%
  mutate(level = reorder(level, success_percent)) %>%
  ggplot(aes(success_percent, level)) +
  geom_col(fill = col_main, width = 0.7) +
  geom_text(aes(label = sprintf("%.1f", success_percent)), hjust = -0.2, size = 2.8) +
  scale_x_continuous(limits = c(0, 100), expand = c(0, 0)) +
  theme(panel.grid.major.y = element_blank()) +
  labs(x = "Summit reached (%)", y = NULL)
save_figure(fig_nat, out, "obj1_success_by_nationality", height = 5)

# Oxygen use and peak height together: oxygen is used mainly on the highest peaks
oxygen_height <- train_all %>%
  mutate(height = cut(heightm, c(0, 7000, 8000, 8800, 9000), right = FALSE,
                      labels = c("Below 7000 m", "7000-7999 m", "8000-8799 m",
                                 "8800 m and above (Everest)")),
         oxygen = coalesce(as.character(oxygen), "Not known (removed)"),
         oxygen = factor(oxygen, c(oxygen_levels, "Not known (removed)"))) %>%
  group_by(height, oxygen) %>%
  summarise(climbers = n(), success_percent = 100 * mean(summit_success),
            .groups = "drop_last") %>%
  mutate(percent_of_height = 100 * climbers / sum(climbers), .after = climbers) %>%
  ungroup()
print(oxygen_height, n = Inf)
save_table(oxygen_height, out, "obj1_oxygen_by_height")

# Success of climbers with a known and with a missing value
missing_success <- bind_rows(lapply(
  c("Oxygen use" = "oxygen", "Age" = "age", "Standard route" = "stdrte",
    "Commercial route" = "comrte"), function(v) {
      m <- is.na(train_all[[v]])
      tibble(missing = sum(m), success_known = 100 * mean(train_all$summit_success[!m]),
             success_missing = 100 * mean(train_all$summit_success[m]))
    }), .id = "variable")
print(missing_success)
save_table(missing_success, out, "obj1_success_by_missing")

# Do climbers of one expedition have the same outcome? Expeditions with at least
# two climbers.
within_expedition <- train_all %>%
  group_by(expid_year) %>%
  summarise(members = n(), summits = sum(summit_success)) %>%
  filter(members >= 2) %>%
  mutate(outcome = case_when(summits == 0 ~ "No climber reached the summit",
                             summits == members ~ "Every climber reached the summit",
                             TRUE ~ "Some climbers reached the summit"),
         outcome = factor(outcome, c("No climber reached the summit",
                                     "Some climbers reached the summit",
                                     "Every climber reached the summit"))) %>%
  count(outcome, name = "expeditions") %>%
  mutate(percent = 100 * expeditions / sum(expeditions))
print(within_expedition)
save_table(within_expedition, out, "obj1_success_within_expeditions")

# ==== Step 2: Binomial GLM with backward elimination ====
f_full <- reformulate(predictors, response = "summit_success")
glm_full <- glm(f_full, family = "binomial", data = train)

# Remove the predictor with the largest p-value while p >= 0.05
glm_red <- glm_full
elimination <- tibble()
repeat {
  d1 <- drop1(glm_red, test = "Chisq")[-1, ]
  worst <- which.max(d1$`Pr(>Chi)`)
  p_worst <- d1$`Pr(>Chi)`[worst]
  remove <- p_worst >= 0.05
  elimination <- bind_rows(elimination, tibble(
    step = nrow(elimination) + 1, least_significant = rownames(d1)[worst],
    lrt = d1$LRT[worst], df = d1$Df[worst], p = p_worst, removed = remove))
  if (!remove) break
  glm_red <- update(glm_red, as.formula(paste(". ~ . -", rownames(d1)[worst])))
}
print(elimination)
save_table(elimination, out, "obj1_glm_elimination")
kept <- attr(terms(glm_red), "term.labels")

# ==== Step 3: The other models ====
f_gam <- summit_success ~ s(age) + s(year) + s(totmembers) + s(tothired) +
  s(height_km) + s(yrs_since_first) + sex + nationality + role + season + host +
  oxygen

# bam() is gam() for large data sets; "fREML" is its fast version of REML
fit_gam <- function(d, formula = f_gam) {
  bam(formula, family = "binomial", data = d, method = "fREML", discrete = TRUE)
}

# A smooth term with an edf of about 1 is a straight line: refit it as linear
gam_edf <- summary(fit_gam(train))$s.table[, "edf"]
gam_linear <- continuous[gam_edf[paste0("s(", continuous, ")")] < 1.1]
for (v in gam_linear) {
  f_gam <- update(f_gam, as.formula(paste0(". ~ . - s(", v, ") + ", v)))
}
gam_smooth <- setdiff(continuous, gam_linear)
print(gam_edf)

# SVM and neural network: dummy variables for the factors, and continuous
# predictors standardised with the mean and SD of the data used for fitting
make_scaler <- function(d) {
  list(mean = sapply(d[continuous], mean), sd = sapply(d[continuous], sd))
}
make_x <- function(d, scaler) {
  for (v in continuous) d[[v]] <- (d[[v]] - scaler$mean[v]) / scaler$sd[v]
  model.matrix(f_full, d)[, -1]
}

# SVM with a linear and with a radial kernel. The linear kernel has no gamma.
# The training time grows about with the square of the number of records. The
# settings are therefore tuned on random samples of 10,000 training climbers.
# The SVM with the chosen settings is then fitted on all training climbers.
SVM_N <- 10000
fit_svm <- function(d, kernel, cost, gamma, n = nrow(d)) {
  set.seed(SEED)
  scaler <- make_scaler(d)
  s <- d[sample(nrow(d), min(n, nrow(d))), ]
  m <- svm(make_x(s, scaler), factor(s$summit_success, levels = c(0, 1)),
           kernel = kernel, cost = cost, gamma = coalesce(gamma, 0), scale = FALSE)
  list(model = m, scaler = scaler)
}
score_svm <- function(fit, d) {
  dv <- attr(predict(fit$model, make_x(d, fit$scaler), decision.values = TRUE),
             "decision.values")
  # the sign depends on which class libsvm saw first; positive = summit here
  if (colnames(dv) == "0/1") -dv[, 1] else dv[, 1]
}

# One hidden layer with a sigmoid output. Overfitting is controlled by the
# weight decay.
fit_nn <- function(d, size, decay) {
  set.seed(SEED)
  scaler <- make_scaler(d)
  m <- nnet(make_x(d, scaler), d$summit_success, size = size, decay = decay,
            entropy = TRUE, maxit = 300, MaxNWts = 5000, trace = FALSE)
  list(model = m, scaler = scaler)
}
score_nn <- function(fit, d) predict(fit$model, make_x(d, fit$scaler))[, 1]

# ==== Step 4: Tuning and cross-validation (existing 10 folds) ====
jobs <- bind_rows(
  tibble(model = c("GLM (full)", "GLM (reduced)", "GAM")),
  crossing(model = "SVM (sample)", kernel = "linear", cost = c(0.1, 1, 10), n = SVM_N),
  crossing(model = "SVM (sample)", kernel = "radial", cost = c(0.5, 2, 8),
           gamma = c(0.01, 0.03, 0.1), n = SVM_N),
  crossing(model = "Neural network", size = c(5, 15, 25), decay = c(1, 5))) %>%
  crossing(fold = 1:10)

fit_score <- function(job) {
  tr <- filter(train, fold != job$fold)
  te <- filter(train, fold == job$fold)
  score <- switch(job$model,
    "GLM (full)"     = predict(glm(f_full, "binomial", tr), te, "response"),
    "GLM (reduced)"  = predict(glm(formula(glm_red), "binomial", tr), te, "response"),
    "GAM"            = predict(fit_gam(tr), te, type = "response"),
    "SVM (sample)"   = ,
    "SVM"            = score_svm(fit_svm(tr, job$kernel, job$cost, job$gamma, job$n), te),
    "Neural network" = score_nn(fit_nn(tr, job$size, job$decay), te))
  auc_of(te$summit_success, score)
}

# Runs the jobs, or reads the saved results of an earlier run
run_cv <- function(jobs, name) {
  file <- file.path(out, paste0(name, ".rds"))
  # saved with the results, to notice when they belong to an older analysis
  inputs <- list(rlang::hash(as.list(train[c("summit_success", "fold", predictors)])),
                 deparse(f_gam), as.data.frame(jobs))
  if (RERUN_CV || !file.exists(file) || !identical(readRDS(file)$inputs, inputs)) {
    # longest jobs first, so that the cores finish at about the same time
    jobs <- arrange(jobs, desc(coalesce(size, 0)), desc(coalesce(cost, 0)))
    res <- run_parallel(seq_len(nrow(jobs)), function(i) fit_score(jobs[i, ]))
    saveRDS(list(inputs = inputs, folds = mutate(jobs, auc = unlist(res))), file)
  }
  readRDS(file)
}

cv_tune <- run_cv(jobs, "obj1_cv_tuning")
svm_best <- cv_tune$folds %>%
  filter(model == "SVM (sample)") %>%
  group_by(kernel, cost, gamma) %>%
  summarise(auc = mean(auc), .groups = "drop") %>%
  slice_max(auc, n = 1, with_ties = FALSE)
cv_svm <- run_cv(tibble(model = "SVM", kernel = svm_best$kernel, cost = svm_best$cost,
                        gamma = svm_best$gamma, n = Inf, size = NA_real_,
                        decay = NA_real_, fold = 1:10),
                 "obj1_cv_svm")
cv_folds <- bind_rows(cv_tune$folds, cv_svm$folds)

cv_all <- cv_folds %>%
  group_by(model, kernel, cost, gamma, size, decay) %>%
  summarise(cv_auc = mean(auc), cv_se = sd(auc) / sqrt(n()), folds = n(),
            .groups = "drop") %>%
  arrange(desc(cv_auc))
stopifnot(all(cv_all$folds == 10))
print(cv_all, n = Inf)
save_table(cv_all, out, "obj1_cv_tuning")

# GLM: keep the reduced model if it loses no more than 0.01 AUC
cv_glm <- filter(cv_all, grepl("GLM", model))
auc_full <- cv_glm$cv_auc[cv_glm$model == "GLM (full)"]
auc_red  <- cv_glm$cv_auc[cv_glm$model == "GLM (reduced)"]
use_reduced <- auc_red >= auc_full - 0.01
glm_name <- if (use_reduced) "GLM (reduced)" else "GLM (full)"
glm_fit  <- if (use_reduced) glm_red else glm_full

# ==== Step 5: Choice of the final model ====
model_order <- c("GLM", "GAM", "SVM", "Neural network")   # most to least interpretable
cv_best <- cv_all %>%
  filter(model %in% c(glm_name, "GAM", "SVM", "Neural network")) %>%
  mutate(cv_model = model, model = if_else(grepl("GLM", model), "GLM", model)) %>%
  group_by(model) %>%
  slice_max(cv_auc, n = 1, with_ties = FALSE) %>%
  ungroup() %>%
  arrange(match(model, model_order))
best_auc <- max(cv_best$cv_auc)
# GLM or GAM if within 0.01 of the best; otherwise the best
simple_ok <- cv_best %>% filter(model %in% c("GLM", "GAM"), cv_auc > best_auc - 0.01)
final_name <- if (nrow(simple_ok) > 0) simple_ok$model[1] else
  cv_best$model[which.max(cv_best$cv_auc)]
cv_best <- mutate(cv_best, final_model = model == final_name)
print(cv_best)
save_table(cv_best, out, "obj1_cv_comparison")

tuned <- function(m, par) cv_best[[par]][cv_best$model == m]

# Refit the chosen settings on the full training set
fits <- run_parallel(setNames(model_order, model_order), function(m) {
  switch(m,
    "GLM" = glm_fit,
    "GAM" = fit_gam(train),
    "SVM" = fit_svm(train, tuned("SVM", "kernel"), tuned("SVM", "cost"),
                    tuned("SVM", "gamma")),
    "Neural network" = fit_nn(train, tuned("Neural network", "size"),
                              tuned("Neural network", "decay")))
})
score <- function(m, d) {
  switch(m,
    "GLM" = as.numeric(predict(fits$GLM, d, type = "response")),
    "GAM" = as.numeric(predict(fits$GAM, d, type = "response")),
    "SVM" = score_svm(fits$SVM, d),
    "Neural network" = score_nn(fits$`Neural network`, d))
}

# ==== Step 6: Validation (validation set used once) ====
y <- valid$summit_success
pred <- lapply(setNames(model_order, model_order), score, d = valid)

# DeLong 95% CI, and a bootstrap that draws whole expeditions as a check:
# DeLong treats climbers of one expedition as independent
roc_of <- function(m) roc(y, pred[[m]], levels = c(0, 1), direction = "<", quiet = TRUE)
rocs <- lapply(setNames(model_order, model_order), roc_of)

fast_auc <- function(y, s) {   # rank formula, same value as pROC::auc
  r <- rank(s); n1 <- sum(y == 1); n0 <- length(y) - n1
  (sum(r[y == 1]) - n1 * (n1 + 1) / 2) / (n1 * n0)
}
rows_by_exp <- split(seq_len(nrow(valid)), valid$expid_year)
set.seed(SEED)
boot <- t(replicate(2000, {
  i <- unlist(rows_by_exp[sample(length(rows_by_exp), replace = TRUE)],
              use.names = FALSE)
  sapply(pred, function(p) fast_auc(y[i], p[i]))
}))

auc_table <- bind_rows(lapply(model_order, function(m) {
  ci <- as.numeric(ci.auc(rocs[[m]], method = "delong"))
  b <- quantile(boot[, m], c(0.025, 0.975))
  tibble(model = m, auc = ci[2], lower = ci[1], upper = ci[3],
         boot_lower = b[[1]], boot_upper = b[[2]],
         final_model = m == final_name)
}))
print(auc_table)
save_table(auc_table, out, "obj1_auc")

# Primary hypothesis: H0 AUC <= 0.80 against H1 AUC > 0.80, final model only
se_delong <- sqrt(var(rocs[[final_name]], method = "delong"))
auc_final <- as.numeric(auc(rocs[[final_name]]))
z <- (auc_final - 0.80) / se_delong
test <- tibble(final_model = final_name, auc = auc_final, se = se_delong,
               z = z, p_one_sided = pnorm(z, lower.tail = FALSE),
               lower_one_sided_95 = auc_final - qnorm(0.95) * se_delong,
               se_boot = sd(boot[, final_name]),
               reject_h0 = pnorm(z, lower.tail = FALSE) < 0.05)
print(test)
save_table(test, out, "obj1_primary_test")

# Fixed colour per model in all figures
# (GLM grey and dashed, GAM blue, as in the Objective 4 chapter)
col_model <- c("GLM" = "grey40", "GAM" = "#1f77b4", "SVM" = "#ff7f0e",
               "Neural network" = "#d62728")
lty_model <- c("GLM" = "dashed", "GAM" = "solid", "SVM" = "dotdash",
               "Neural network" = "solid")

roc_df <- bind_rows(lapply(model_order, function(m) {
  tibble(model = m, fpr = 1 - rocs[[m]]$specificities,
         tpr = rocs[[m]]$sensitivities) %>% arrange(fpr, tpr)
})) %>% mutate(model = factor(model, model_order))
fig_roc <- ggplot(roc_df, aes(fpr, tpr, colour = model, linetype = model)) +
  geom_abline(colour = "grey80") +
  geom_line(linewidth = 0.8) +
  scale_colour_manual(values = col_model, name = NULL) +
  scale_linetype_manual(values = lty_model, name = NULL) +
  guides(colour = guide_legend(nrow = 2), linetype = guide_legend(nrow = 2)) +
  coord_equal() +
  theme(text = element_text(size = 9)) +
  labs(x = "1 - specificity", y = "Sensitivity", title = "ROC curves")
# saved in step 8, together with the permutation importance

## ---- Confusion matrices ----
# Predicted class: "Summit" if the predicted probability is at least 0.5, or the
# decision score of the SVM at least 0
cutoff <- c("GLM" = 0.5, "GAM" = 0.5, "SVM" = 0, "Neural network" = 0.5)
as_class <- function(x) {
  factor(x, levels = c(FALSE, TRUE), labels = c("No summit", "Summit"))
}
cms <- lapply(setNames(model_order, model_order), function(m) {
  caret::confusionMatrix(data = as_class(pred[[m]] >= cutoff[[m]]),
                         reference = as_class(y == 1), positive = "Summit")
})
print(cms)
confusion <- bind_rows(lapply(model_order, function(m) {
  cm <- cms[[m]]
  tibble(model = m, cutoff = cutoff[[m]],
         tp = cm$table["Summit", "Summit"], fp = cm$table["Summit", "No summit"],
         fn = cm$table["No summit", "Summit"], tn = cm$table["No summit", "No summit"],
         accuracy = cm$overall[["Accuracy"]],
         accuracy_lower = cm$overall[["AccuracyLower"]],
         accuracy_upper = cm$overall[["AccuracyUpper"]],
         no_information_rate = cm$overall[["AccuracyNull"]],
         kappa = cm$overall[["Kappa"]],
         sensitivity = cm$byClass[["Sensitivity"]],
         specificity = cm$byClass[["Specificity"]],
         ppv = cm$byClass[["Pos Pred Value"]], npv = cm$byClass[["Neg Pred Value"]],
         balanced_accuracy = cm$byClass[["Balanced Accuracy"]])
}))
save_table(confusion, out, "obj1_classification")

# ==== Step 7a: Output of the GLM ====
print(summary(glm_fit))

# Readable names of the predictors and of the coefficients
glm_terms <- c(age = "Age", year = "Calendar year", totmembers = "Team members",
               tothired = "Hired staff", oxygen = "Oxygen use",
               height_km = "Peak height", yrs_since_first = "Years since first ascent",
               sex = "Sex", role = "Role", nationality = "Nationality",
               season = "Season", host = "Host country")
predictor_of <- function(n) {   # "sexMale" belongs to "sex"
  v <- names(glm_terms)[startsWith(n, names(glm_terms))]
  v[which.max(nchar(v))]
}
short_level <- function(x) sub(oxygen_none, "not used", x, fixed = TRUE)
term_label <- function(n) {
  if (n == "(Intercept)") return("Intercept")
  v <- predictor_of(n)
  if (n == v) return(glm_terms[[v]])
  paste0(glm_terms[[v]], ": ", short_level(sub(v, "", n, fixed = TRUE)))
}

## ---- Coefficients and fit ----
# Table of coefficients with readable names, for the GLM and the GAM
coef_table <- function(x) {
  tibble(term = unname(sapply(rownames(x), term_label)), estimate = x[, 1],
         se = x[, 2], z = x[, 3], p = x[, 4])
}
save_table(coef_table(summary(glm_fit)$coefficients), out, "obj1_glm_coefficients")
glm_stats <- tibble(null_deviance = glm_fit$null.deviance, null_df = glm_fit$df.null,
                    residual_deviance = glm_fit$deviance,
                    residual_df = glm_fit$df.residual, aic = AIC(glm_fit))
print(glm_stats)
save_table(glm_stats, out, "obj1_glm_fit")

## ---- Odds ratios ----
# Two sets of 95% CIs: the usual ones, and ones with standard errors clustered
# by expedition, because climbers of one expedition are not independent.
or_scale <- c(age = 10, year = 10, totmembers = 5, tothired = 1, height_km = 1,
              yrs_since_first = 10)
or_unit <- c(age = "per 10 years", year = "per 10 years",
             totmembers = "per 5 people", tothired = "per 1 person",
             height_km = "per 1000 m",
             yrs_since_first = "per 10 years")

comparison_of <- function(n) {   # "per 10 years" or "Male vs Female"
  v <- predictor_of(n)
  if (v %in% names(or_unit)) return(or_unit[[v]])
  short_level(paste(sub(paste0("^", v), "", n), "vs", levels(train[[v]])[1]))
}
scale_of <- function(n) {
  v <- predictor_of(n)
  if (v %in% names(or_scale)) or_scale[[v]] else 1
}

b <- coef(glm_fit)
se <- sqrt(diag(vcov(glm_fit)))
se_cl <- sqrt(diag(vcovCL(glm_fit, cluster = train$expid_year)))
or_table <- bind_rows(lapply(names(b)[-1], function(n) {
  v <- predictor_of(n)
  k <- scale_of(n)
  tibble(predictor = glm_terms[[v]], comparison = comparison_of(n),
         or = exp(k * b[[n]]),
         lower = exp(k * (b[[n]] - 1.96 * se[[n]])),
         upper = exp(k * (b[[n]] + 1.96 * se[[n]])),
         lower_clustered = exp(k * (b[[n]] - 1.96 * se_cl[[n]])),
         upper_clustered = exp(k * (b[[n]] + 1.96 * se_cl[[n]])),
         p_clustered = 2 * pnorm(-abs(b[[n]] / se_cl[[n]])))
}))
print(or_table, n = Inf, width = Inf)
save_table(or_table, out, "obj1_glm_odds_ratios")

# Likelihood-ratio test, and Wald test with clustered standard errors
V_cl <- vcovCL(glm_fit, cluster = train$expid_year)
lr_tests <- drop1(glm_fit, test = "Chisq")[-1, ]
asg <- attr(model.matrix(glm_fit), "assign")
term_names <- attr(terms(glm_fit), "term.labels")
lrt_table <- bind_rows(lapply(term_names, function(v) {
  i <- which(asg == match(v, term_names))
  wald <- as.numeric(b[i] %*% solve(V_cl[i, i]) %*% b[i])
  tibble(predictor = glm_terms[[v]], df = length(i),
         lrt = lr_tests[v, "LRT"], p = lr_tests[v, "Pr(>Chi)"],
         wald_clustered = wald,
         p_clustered = pchisq(wald, length(i), lower.tail = FALSE))
})) %>% arrange(desc(lrt))
print(lrt_table)
save_table(lrt_table, out, "obj1_glm_tests")

# Figure with the odds ratios as text. Nationality is in the model and in the
# table, but not in the figure.
fig_or <- or_table %>%
  filter(predictor != "Nationality") %>%
  mutate(label = paste0(predictor, ": ", comparison),
         label = factor(label, levels = rev(label)),
         text = sprintf("%s   %s", est_ci(or, lower_clustered, upper_clustered),
                        ifelse(p_clustered < 0.001, "p<0.001",
                               sprintf("p=%.3f", p_clustered)))) %>%
  ggplot(aes(or, label)) +
  geom_vline(xintercept = 1, colour = "grey60") +
  geom_segment(aes(x = lower_clustered, xend = upper_clustered, yend = label),
               colour = col_main, linewidth = 0.8) +
  geom_point(size = 2, colour = col_main) +
  geom_text(aes(x = Inf, label = text), hjust = 0, size = 2.7) +
  scale_x_log10(labels = scales::label_number(drop0trailing = TRUE)) +
  coord_cartesian(clip = "off") +
  theme(plot.margin = margin(5, 135, 5, 5), axis.text = element_text(size = 8),
        axis.title = element_text(size = 9)) +
  labs(x = "Odds ratio for reaching the summit (log scale)", y = NULL)
save_figure(fig_or, out, "obj1_glm_odds_ratios", height = 3.6)

# ==== Step 7b: Output of the GAM ====
gam_summary <- summary(fits$GAM)
print(gam_summary)
save_table(coef_table(gam_summary$p.table), out, "obj1_gam_coefficients")
# Odds ratios of the categorical predictors (and of terms refitted as linear)
gam_or <- bind_rows(lapply(rownames(gam_summary$p.table)[-1], function(n) {
  est <- gam_summary$p.table[n, ]
  tibble(predictor = glm_terms[[predictor_of(n)]], comparison = comparison_of(n),
         or = exp(scale_of(n) * est[[1]]),
         lower = exp(scale_of(n) * (est[[1]] - 1.96 * est[[2]])),
         upper = exp(scale_of(n) * (est[[1]] + 1.96 * est[[2]])), p = est[[4]])
}))
print(gam_or, n = Inf)
save_table(gam_or, out, "obj1_gam_odds_ratios")
gam_stats <- tibble(deviance_explained = 100 * gam_summary$dev.expl,
                    r_sq_adj = gam_summary$r.sq, n = gam_summary$n,
                    linear_terms = paste(glm_terms[gam_linear], collapse = ", "))
print(gam_stats)
save_table(gam_stats, out, "obj1_gam_fit")

# Basis dimension check, the table printed by gam.check(). Its residual plots are
# not used: for a 0/1 outcome they show two bands whatever the model.
set.seed(SEED)
basis <- k.check(fits$GAM)
print(basis)
save_table(tibble(term = rownames(basis), k = basis[, "k'"], edf = basis[, "edf"],
                  k_index = basis[, "k-index"], p = basis[, "p-value"]),
           out, "obj1_gam_check")

## ---- Smooth functions ----
smooth_terms <- as.data.frame(gam_summary$s.table)
smooth_terms <- tibble(term = rownames(smooth_terms), edf = smooth_terms$edf,
                       chi_sq = smooth_terms$Chi.sq, p = smooth_terms$`p-value`)
print(smooth_terms)
save_table(smooth_terms, out, "obj1_gam_smooths")

smooth_df <- bind_rows(lapply(gam_smooth, function(v) {
  # range between the 1st and 99th percentile, where there are enough climbers
  q <- quantile(train[[v]], c(0.01, 0.99))
  g <- train[rep(1, 200), ]
  g[[v]] <- seq(q[1], q[2], length.out = 200)
  p <- predict(fits$GAM, g, type = "terms", se.fit = TRUE,
               terms = paste0("s(", v, ")"), discrete = FALSE)
  tibble(predictor = glm_terms[[v]], x = g[[v]], effect = p$fit[, 1],
         lower = effect - 1.96 * p$se.fit[, 1],
         upper = effect + 1.96 * p$se.fit[, 1])
}))
save_table(smooth_df, out, "obj1_gam_smooth_curves")
# Shown as odds ratios: the odds compared with the average of the smooth function
units <- c("Age" = "Age (years)", "Peak height" = "Peak height (km)",
           "Team members" = "Team members", "Hired staff" = "Hired staff",
           "Calendar year" = "Calendar year",
           "Years since first ascent" = "Years since first ascent")
edf_text <- sprintf("%s, edf %.1f", units[glm_terms[gam_smooth]],
                    smooth_terms$edf[match(paste0("s(", gam_smooth, ")"), smooth_terms$term)])
names(edf_text) <- glm_terms[gam_smooth]
fig_gam <- ggplot(smooth_df, aes(x, exp(effect))) +
  geom_hline(yintercept = 1, colour = "grey60") +
  geom_ribbon(aes(ymin = exp(lower), ymax = exp(upper)), fill = col_main, alpha = 0.2) +
  scale_y_log10(labels = scales::label_number(drop0trailing = TRUE)) +
  geom_line(colour = col_main, linewidth = 1) +
  facet_wrap(~ predictor, scales = "free_x", labeller = as_labeller(edf_text)) +
  theme(panel.spacing.x = unit(1.2, "lines"), strip.text = element_text(size = 9),
        axis.text = element_text(size = 8), axis.title = element_text(size = 9)) +
  labs(x = NULL, y = "Odds ratio (log scale)")
save_figure(fig_gam, out, "obj1_gam_smooths", height = 3.4)

# ==== Step 7c: Output of the SVM ====
svm_model <- fits$SVM$model
print(summary(svm_model))
sv_class <- svm_model$levels[svm_model$labels]   # class order of nSV
svm_stats <- tibble(kernel = tuned("SVM", "kernel"), cost = svm_model$cost,
                    gamma = tuned("SVM", "gamma"), climbers = nrow(train),
                    support_vectors = svm_model$tot.nSV,
                    sv_no_summit = svm_model$nSV[match("0", sv_class)],
                    sv_summit = svm_model$nSV[match("1", sv_class)])
print(svm_stats)
save_table(svm_stats, out, "obj1_svm_summary")

## ---- Classification plot ----
# Predicted class by calendar year and peak height, for two oxygen groups. The
# other predictors are held at their median or most frequent value.
typical <- train[1, ]
for (v in predictors) {
  typical[[v]] <- if (v %in% continuous) median(train[[v]]) else
    factor(names(which.max(table(train[[v]]))), levels = levels(train[[v]]))
}
panels <- c("Not used" = oxygen_none, "Sleeping and climbing" = "Sleeping and climbing")
panel_of <- function(x) {
  factor(names(panels)[match(x, panels)], levels = names(panels))
}
axes <- expand_grid(year = seq(min(train$year), max(train$year), length.out = 120),
                    height_km = seq(min(train$height_km), max(train$height_km),
                                    length.out = 120),
                    oxygen = factor(unname(panels), levels = levels(train$oxygen)))
grid <- typical[rep(1, nrow(axes)), ]
grid[names(axes)] <- axes
grid$class <- as_class(score("SVM", grid) >= 0)
grid$panel <- panel_of(grid$oxygen)
svm_areas <- grid %>%
  group_by(panel) %>%
  summarise(summit_percent = 100 * mean(class == "Summit"))
print(svm_areas)
save_table(svm_areas, out, "obj1_svm_areas")
set.seed(SEED)
dots <- train %>%
  filter(oxygen %in% panels) %>%
  group_by(oxygen) %>%
  slice_sample(n = 500) %>%
  ungroup() %>%
  mutate(class = as_class(summit_success == 1), panel = panel_of(oxygen))
col_class <- c("No summit" = "#d62728", "Summit" = "#1f77b4")
fig_svm <- ggplot(grid, aes(year, 1000 * height_km)) +
  geom_raster(aes(fill = class), alpha = 0.25) +
  geom_point(data = dots, aes(colour = class, shape = class), size = 0.8, alpha = 0.7) +
  facet_wrap(~ panel) +
  scale_fill_manual(values = col_class, name = "Predicted (area)", drop = FALSE) +
  scale_colour_manual(values = col_class, name = "Observed (points)", drop = FALSE) +
  scale_shape_manual(values = c("No summit" = 4, "Summit" = 16),
                     name = "Observed (points)", drop = FALSE) +
  theme(legend.position = "right", panel.spacing = unit(1.2, "lines"),
        text = element_text(size = 9)) +
  labs(x = "Calendar year", y = "Peak height (m)")
save_figure(fig_svm, out, "obj1_svm_classification", height = 2.6)

# ==== Step 7d: Output of the neural network ====
nn_model <- fits$`Neural network`$model
print(nn_model)
nn_stats <- tibble(inputs = nn_model$n[1], hidden_units = nn_model$n[2],
                   outputs = nn_model$n[3], weights = length(nn_model$wts),
                   decay = nn_model$decay, converged = nn_model$convergence == 0)
print(nn_stats)
save_table(nn_stats, out, "obj1_nn_summary")

## ---- Tuning ----
fig_nn_tuning <- cv_all %>%
  filter(model == "Neural network") %>%
  mutate(decay = factor(decay)) %>%
  ggplot(aes(size, cv_auc, colour = decay, shape = decay)) +
  geom_line(linewidth = 0.8) +
  geom_point(size = 2.5) +
  scale_x_continuous(breaks = sort(unique(jobs$size))) +
  scale_colour_manual(values = c("#1f77b4", "#ff7f0e"), name = "Weight decay") +
  scale_shape_discrete(name = "Weight decay") +
  theme(text = element_text(size = 9), legend.position = "top") +
  labs(x = "Hidden units", y = "Cross-validated AUC")

## ---- Diagram of the network ----
# One line per weight. nnet stores them by receiving unit: first its bias, then
# one weight per unit of the layer before. The inputs for nationality are part of
# the network but not drawn.
n_in <- nn_model$n[1]
n_hid <- nn_model$n[2]
inputs <- unname(sapply(colnames(make_x(train, fits$`Neural network`$scaler)),
                        term_label))
drawn <- which(!startsWith(inputs, "Nationality"))
spread <- function(n) if (n == 1) 0.5 else seq(1, 0, length.out = n)
nodes <- bind_rows(
  tibble(id = paste0("i", drawn), x = 0, y = spread(length(drawn)),
         label = inputs[drawn]),
  tibble(id = paste0("h", 1:n_hid), x = 1, y = 0.1 + 0.8 * spread(n_hid),
         label = paste0("H", 1:n_hid)),
  tibble(id = "o1", x = 2, y = 0.5, label = "Summit"))
edges <- bind_rows(
  crossing(to = 1:n_hid, from = 0:n_in) %>%
    mutate(to = paste0("h", to), from = paste0("i", from)),
  tibble(to = "o1", from = paste0("h", 0:n_hid))) %>%
  mutate(weight = nn_model$wts) %>%
  filter(from %in% nodes$id) %>%   # biases and nationality are not drawn
  mutate(x = nodes$x[match(from, nodes$id)], y = nodes$y[match(from, nodes$id)],
         xend = nodes$x[match(to, nodes$id)], yend = nodes$y[match(to, nodes$id)],
         sign = if_else(weight > 0, "Positive", "Negative"))
fig_nn <- ggplot() +
  geom_segment(data = arrange(edges, abs(weight)),
               aes(x, y, xend = xend, yend = yend, colour = sign,
                   linewidth = abs(weight), alpha = abs(weight))) +
  geom_point(data = nodes, aes(x, y), size = 2.5, colour = "grey25") +
  geom_text(data = filter(nodes, x == 0), aes(x - 0.04, y, label = label),
            hjust = 1, size = 2.3) +
  geom_text(data = filter(nodes, x == 1), aes(x, y, label = label),
            vjust = -0.8, size = 2.2) +
  geom_text(data = filter(nodes, x == 2), aes(x + 0.05, y, label = label),
            hjust = 0, size = 2.6) +
  scale_colour_manual(values = c("Positive" = "#1f77b4", "Negative" = "#d62728"),
                      name = "Weight") +
  scale_linewidth(range = c(0.1, 1.5), guide = "none") +
  scale_alpha(range = c(0.1, 0.9), guide = "none") +
  scale_x_continuous(limits = c(-1.45, 2.45)) +
  theme_void(base_size = 12) +
  theme(legend.position = "bottom", text = element_text(size = 9))
save_figure(fig_nn_tuning + fig_nn + plot_layout(widths = c(1, 2.6)), out,
            "obj1_neural_network", height = 3.1)

# ==== Step 8: Permutation importance (validation set) ====
# Mean drop in AUC over repeated permutations of one predictor
N_PERM <- 10
perm_jobs <- crossing(model = model_order, predictor = predictors, rep = 1:N_PERM)
drops <- run_parallel(seq_len(nrow(perm_jobs)), function(i) {
  set.seed(SEED + perm_jobs$rep[i])
  d <- valid
  v <- perm_jobs$predictor[i]
  d[[v]] <- d[[v]][sample(nrow(d))]
  m <- perm_jobs$model[i]
  fast_auc(y, pred[[m]]) - fast_auc(y, score(m, d))
})
importance <- perm_jobs %>%
  mutate(drop = unlist(drops)) %>%
  group_by(model, predictor) %>%
  summarise(auc_drop = mean(drop), sd = sd(drop), .groups = "drop") %>%
  group_by(model) %>%
  mutate(rank = rank(-auc_drop, ties.method = "min")) %>%
  ungroup() %>%
  mutate(predictor = unname(glm_terms[predictor]))
print(importance %>% select(-sd, -auc_drop) %>%
        pivot_wider(names_from = model, values_from = rank))
save_table(importance, out, "obj1_permutation_importance")

fig_imp <- importance %>%
  mutate(model = factor(model, model_order),
         predictor = reorder(predictor, auc_drop)) %>%
  ggplot(aes(auc_drop, predictor, colour = model, shape = model)) +
  geom_vline(xintercept = 0, colour = "grey60") +
  geom_point(size = 2, alpha = 0.85) +
  scale_colour_manual(values = col_model, name = NULL) +
  scale_shape_manual(values = c(16, 17, 15, 18), name = NULL) +
  guides(colour = guide_legend(nrow = 2), shape = guide_legend(nrow = 2)) +
  theme(text = element_text(size = 9)) +
  labs(x = "Decrease in AUC", y = NULL, title = "Permutation importance")
save_figure((fig_roc + fig_imp) &
              theme(legend.margin = margin(0, 0, 0, 0), legend.key.height = unit(0.8, "lines")),
            out, "obj1_roc_importance", height = 3)

# ==== Sensitivity analyses (protocol 5.8) ====
# All of them: AUC (95% CI) of the GLM and the GAM in the validation set
auc_ci <- function(analysis, model, y, score) {
  ci <- as.numeric(ci.auc(roc(y, as.numeric(score), levels = c(0, 1),
                              direction = "<", quiet = TRUE)))
  tibble(analysis = analysis, model = model, climbers = length(y), auc = ci[2],
         lower = ci[1], upper = ci[3])
}
two_models <- c("GLM", "GAM")
sens_main <- bind_rows(lapply(two_models, function(m) {
  auc_ci("Main analysis", m, y, pred[[m]])
}))

## ---- Calendar period: AUC within periods, models not refitted ----
period <- period_of(valid$year)
sens_period <- bind_rows(lapply(levels(period), function(l) {
  i <- which(period == l)
  bind_rows(lapply(two_models, function(m) {
    auc_ci(paste("Period", l), m, y[i], pred[[m]][i])
  }))
}))

## ---- Oxygen: GLM and GAM without oxygen use ----
# Oxygen use is recorded during the expedition, so it is not known beforehand.
# Same climbers with and without it.
sens_oxygen <- bind_rows(lapply(two_models, function(m) {
  f <- update(if (m == "GLM") formula(glm_fit) else f_gam, . ~ . - oxygen)
  fit <- if (m == "GLM") glm(f, "binomial", train) else fit_gam(train, f)
  auc_ci("Without oxygen use", m, y, predict(fit, valid))
}))

## ---- Route: GLM and GAM with stdrte and comrte added ----
# Same climbers with and without the route variables (known route only)
tr_r <- filter(train, !is.na(stdrte), !is.na(comrte))
va_r <- filter(valid, !is.na(stdrte), !is.na(comrte))
sens_route <- bind_rows(lapply(two_models, function(m) {
  f0 <- if (m == "GLM") formula(glm_fit) else f_gam
  f1 <- update(f0, . ~ . + stdrte + comrte)
  fit <- function(f) if (m == "GLM") glm(f, "binomial", tr_r) else fit_gam(tr_r, f)
  bind_rows(
    auc_ci("Known route, main predictors", m, va_r$summit_success, predict(fit(f0), va_r)),
    auc_ci("Known route, with route variables", m, va_r$summit_success,
           predict(fit(f1), va_r)))
})) %>% arrange(desc(analysis == "Known route, main predictors"))

sensitivity <- bind_rows(sens_main, sens_oxygen, sens_route, sens_period)
print(sensitivity, n = Inf)
save_table(sensitivity, out, "obj1_sensitivity")

capture.output(sessionInfo(), file = file.path(out, "obj1_session_info.txt"))
