# ==============================================================================
# Project:    Applied Machine Learning and Predictive Modeling 1 - Group Project
# Purpose:    Descriptive analysis of the expeditions and climbers (protocol 5.2)
# Input:      Analysis data/climbers.rds, expeditions.rds
# Output:     Reports/descriptive/ (tables .csv, figures .png)
# Report:     Scripts/01_descriptive.qmd reads the output of this script
#
# This script describes every predictor used in Objectives 1 to 4. Summaries of an
# outcome (summit success, deaths, time to summit) are in the script of the objective.
# ==============================================================================

# ==== Setup ====
library(tidyr)
library(patchwork)
library(here)
here::i_am("Scripts/helpers.R")   # paths start at the project folder
source(here("Scripts", "helpers.R"))
theme_set(theme_report)

out <- output_dir("descriptive")

# Oxygen use as in 02_obj1_summit_success.R: change it in both scripts.
# The first group holds climbers who used no oxygen, and those who used it only
# for other reasons (descent, medical). Missing: the database does not say
# whether, or for what, oxygen was used.
oxygen_none <- "Not used, or not used while climbing or sleeping"
oxygen_levels <- c(oxygen_none, "Sleeping only", "Climbing only",
                   "Sleeping and climbing")
yes_no <- function(x) factor(x, levels = c(FALSE, TRUE), labels = c("No", "Yes"))

period_of <- function(year) {
  cut(year, c(1949, 1989, 1999, 2009, 2019, 2025),
      labels = c("1950-1989", "1990-1999", "2000-2009", "2010-2019", "2020-2025"))
}
expeditions <- load_expeditions() %>%
  mutate(stdrte = yes_no(stdrte), comrte = yes_no(comrte), period = period_of(year),
         hired_percent = 100 * prop_hired, female_percent = 100 * prop_female,
         peak_group = recode(peak_group, EVER = "Everest", AMAD = "Ama Dablam",
                             CHOY = "Cho Oyu", MANA = "Manaslu", LHOT = "Lhotse",
                             DHA1 = "Dhaulagiri I", MAKA = "Makalu", BARU = "Baruntse",
                             ANN1 = "Annapurna I", PUMO = "Pumori", HIML = "Himlung Himal",
                             KANG = "Kangchenjunga", PUTH = "Putha Hiunchuli",
                             ANN4 = "Annapurna IV", TILI = "Tilicho", TUKU = "Tukuche",
                             NUPT = "Nuptse"))
climbers <- load_climbers() %>%
  mutate(stdrte = yes_no(stdrte), comrte = yes_no(comrte), period = period_of(year),
         oxygen = case_when(
           mo2climb & mo2sleep ~ "Sleeping and climbing",
           mo2climb ~ "Climbing only",
           mo2sleep ~ "Sleeping only",
           mo2none | mo2descent | mo2medical ~ oxygen_none),
         oxygen = factor(oxygen, levels = oxygen_levels))

# Every predictor of Objectives 1 to 4, with the objectives that use it. Objectives
# 3 and 4: the models of the report; Objective 2: protocol, Table 1.
variables <- tribble(
  ~name,             ~label,                              ~unit,        ~type, ~objectives,
  "age",             "Age (years)",                       "climber",    "num", "1, 2",
  "year",            "Calendar year",                     "expedition", "num", "1, 2, 3, 4",
  "totmembers",      "Team members (without hired staff)", "expedition", "num", "1",
  "tothired",        "Hired staff",                       "expedition", "num", "1",
  "team_size",       "Team size (members and hired staff)", "expedition", "num", "2, 3, 4",
  "hired_percent",   "Share of hired staff (%)",          "expedition", "num", "4",
  "mean_age",        "Mean age of the team (years)",      "expedition", "num", "4",
  "female_percent",  "Share of women (%)",                "expedition", "num", "4",
  "heightm",         "Peak height (m)",                   "expedition", "num", "1, 2, 4",
  "yrs_since_first", "Years since first ascent",          "expedition", "num", "1, 2",
  "sex",             "Sex",                               "climber",    "cat", "1, 2",
  "role",            "Role",                              "climber",    "cat", "1, 2",
  "age_group",       "Age group",                         "climber",    "cat", "2",
  "oxygen",          "Oxygen use",                        "climber",    "cat", "1",
  "nationality",     "Nationality",                       "climber",    "cat", "1, 2",
  "period",          "Calendar period",                   "expedition", "cat", "1",
  "season",          "Season",                            "expedition", "cat", "1, 2, 3, 4",
  "host",            "Host country",                      "expedition", "cat", "1, 2, 3, 4",
  "stdrte",          "Standard route",                    "expedition", "cat", "1, 4",
  "comrte",          "Commercial route",                  "expedition", "cat", "1, 4",
  "peak_group",      "Peak",                              "expedition", "cat", "3, 4",
  "agency_group",    "Agency",                            "expedition", "cat", "4")
labels <- setNames(variables$label, variables$name)
unit_of <- setNames(variables$unit, variables$name)
objectives <- setNames(variables$objectives, variables$name)
num <- variables$name[variables$type == "num"]
cat_all <- variables$name[variables$type == "cat"]
many_levels <- c("nationality", "peak_group", "agency_group")   # own figure

# Values of a variable: one per climber record or one per expedition
data_of <- function(v) if (unit_of[[v]] == "climber") climbers else expeditions
values <- function(v) data_of(v)[[v]]

# ==== Study population ====
table_num <- bind_rows(lapply(num, function(v) {
  x <- values(v)
  q <- quantile(x, c(0.25, 0.5, 0.75), na.rm = TRUE)
  tibble(variable = labels[[v]], objectives = objectives[[v]], unit = unit_of[[v]],
         n = sum(!is.na(x)), missing = sum(is.na(x)),
         mean = mean(x, na.rm = TRUE), median = q[[2]], q1 = q[[1]], q3 = q[[3]],
         min = min(x, na.rm = TRUE), max = max(x, na.rm = TRUE))
}))
# One row per level, percentages of the known values
table_cat <- bind_rows(lapply(cat_all, function(v) {
  x <- droplevels(values(v))
  tibble(variable = labels[[v]], objectives = objectives[[v]], unit = unit_of[[v]],
         level = levels(x), n = as.integer(table(x)), percent = 100 * n / sum(n),
         missing = sum(is.na(x)))
}))
print(table_num, width = Inf)
print(table_cat, n = Inf)
save_table(table_num, out, "descriptive_continuous")
save_table(table_cat, out, "descriptive_categorical")

fig_num <- bind_rows(lapply(num, function(v) {
  tibble(name = labels[[v]], value = as.numeric(values(v)))
})) %>%
  filter(!is.na(value)) %>%
  mutate(name = factor(name, levels = labels[num])) %>%
  ggplot(aes(x = value, y = "")) +
  geom_boxplot(fill = col_light, colour = col_main, width = 0.5,
               outlier.size = 0.5, outlier.alpha = 0.2) +
  facet_wrap(~ name, scales = "free_x", ncol = 5, labeller = label_wrap_gen(18)) +
  scale_x_continuous(breaks = scales::breaks_extended(4)) +
  theme(axis.ticks.y = element_blank(), panel.grid.major.y = element_blank(),
        panel.spacing.x = unit(1, "lines"), strip.text = element_text(size = 8.5),
        axis.text.x = element_text(size = 7), plot.margin = margin(5, 16, 5, 5)) +
  labs(x = NULL, y = NULL)
save_figure(fig_num, out, "descriptive_continuous", height = 2.6)

bar_chart <- function(v, wrap = 11) {
  d <- filter(table_cat, variable == labels[[v]])
  d$level <- factor(d$level, levels = d$level)
  ggplot(d, aes(level, percent)) +
    geom_col(fill = col_main, width = 0.7) +
    geom_text(aes(label = sprintf("%.1f", percent)), vjust = -0.3, size = 2.6) +
    scale_x_discrete(labels = scales::label_wrap(wrap)) +
    scale_y_continuous(limits = c(0, 108), breaks = c(0, 50, 100), expand = c(0, 0)) +
    theme(axis.text.x = element_text(size = 7, lineheight = 0.85),
          axis.text.y = element_text(size = 7), panel.grid.major.x = element_blank(),
          panel.grid.minor = element_blank(), plot.title = element_text(size = 9.5)) +
    labs(x = NULL, y = NULL, title = paste(labels[[v]], "(%)"))
}
b <- lapply(setNames(cat_all, cat_all), bar_chart)
b$oxygen <- bar_chart("oxygen", wrap = 20)
b$period <- bar_chart("period", wrap = 5)
save_figure((b$sex | b$role | b$age_group | b$host) /
              (b$oxygen | b$season) /
              (b$period + b$stdrte + b$comrte + plot_layout(widths = c(2, 1, 1))),
            out, "descriptive_categorical", height = 4.6)

# Variables with many levels: the ten largest groups, without "Other" (all levels
# are in the table)
top_chart <- function(v) {
  table_cat %>%
    filter(variable == labels[[v]], level != "Other") %>%
    slice_max(n, n = 10, with_ties = FALSE) %>%
    mutate(level = reorder(level, n)) %>%
    ggplot(aes(percent, level)) +
    geom_col(fill = col_main, width = 0.7) +
    geom_text(aes(label = sprintf("%.1f", percent)), hjust = -0.15, size = 2.6) +
    scale_x_continuous(expand = expansion(mult = c(0, 0.22))) +
    scale_y_discrete(labels = function(x) stringr::str_trunc(x, 20)) +
    theme(axis.text.y = element_text(size = 7.5), axis.text.x = element_text(size = 7),
          panel.grid.major.y = element_blank(), plot.title = element_text(size = 9.5)) +
    labs(x = NULL, y = NULL, title = paste(labels[[v]], "(%)"))
}
save_figure(wrap_plots(lapply(many_levels, top_chart), nrow = 1), out,
            "descriptive_many_levels", height = 2.5)

# ==== Missing values ====
# Per climber record or per expedition, overall and by calendar period
missing <- bind_rows(lapply(variables$name, function(v) {
  d <- data_of(v)
  m <- is.na(d[[v]])
  by_period <- 100 * tapply(m, d$period, mean)
  tibble(variable = labels[[v]], unit = unit_of[[v]], missing = sum(m),
         percent = 100 * mean(m), !!!by_period)
})) %>%
  arrange(desc(percent))
print(missing, n = Inf)
save_table(missing, out, "descriptive_missing")

# ==== Training set compared with validation set ====
# Variables of Objective 1, in climber records
obj1 <- variables$name[grepl("1", variables$objectives)]
fmt_num <- function(x) {
  q <- quantile(x, c(0.5, 0.25, 0.75), na.rm = TRUE)
  sprintf("%.0f (%.0f\u2013%.0f)", q[1], q[2], q[3])
}
# Standardised mean difference: below 0.1 is usually seen as balanced
smd <- function(x, set) {
  m <- tapply(x, set, mean, na.rm = TRUE)
  v <- tapply(x, set, var, na.rm = TRUE)
  unname((m["train"] - m["validation"]) / sqrt(mean(v)))
}
sets <- split(climbers, climbers$set)[c("train", "validation")]

# Categorical variables: share of the most frequent level, largest SMD of all levels
split_table <- bind_rows(lapply(obj1, function(v) {
  if (v %in% num) {
    tibble(variable = labels[[v]], statistic = "Median (Q1\u2013Q3)",
           training = fmt_num(sets$train[[v]]), validation = fmt_num(sets$validation[[v]]),
           smd = abs(smd(climbers[[v]], climbers$set)))
  } else {
    l <- names(which.max(table(climbers[[v]])))
    share <- sapply(sets, function(d) 100 * mean(d[[v]] == l, na.rm = TRUE))
    all_smd <- sapply(levels(droplevels(climbers[[v]])), function(k)
      abs(smd(as.numeric(climbers[[v]] == k), climbers$set)))
    tibble(variable = labels[[v]], statistic = paste0(l, " (%)"),
           training = sprintf("%.1f", share[1]), validation = sprintf("%.1f", share[2]),
           smd = max(all_smd))
  }
}))
set_sizes <- climbers %>%
  group_by(set) %>%
  summarise(expeditions = n_distinct(expid_year), climbers = n()) %>%
  mutate(expeditions_percent = 100 * expeditions / sum(expeditions),
         climbers_percent = 100 * climbers / sum(climbers))
print(split_table, n = Inf)
print(set_sizes)
save_table(split_table, out, "descriptive_train_vs_validation")
save_table(set_sizes, out, "descriptive_set_sizes")

# ==== Collinearity ====
# Predictors of Objective 1, training set only. For factors, car::vif gives the
# generalised VIF; GVIF^(1/(2*Df)) squared is comparable with the usual VIF.
train <- climbers %>%
  filter(set == "train") %>%
  droplevels()
vif_fit <- glm(summit_success ~ age + sex + nationality + role + year + season +
                 host + totmembers + tothired + oxygen + heightm + yrs_since_first,
               family = "binomial", data = train)
v <- car::vif(vif_fit)
# Strongest Spearman rank correlation with another continuous predictor
cont <- intersect(num, rownames(v))
r <- cor(train[cont], method = "spearman", use = "pairwise.complete.obs")
diag(r) <- 0
partner <- cont[apply(abs(r), 1, which.max)]
collinearity <- tibble(predictor = unname(labels[rownames(v)]),
                       vif = v[, "GVIF^(1/(2*Df))"]^2) %>%
  left_join(tibble(predictor = unname(labels[cont]), strongest = unname(labels[partner]),
                   correlation = r[cbind(cont, partner)]), by = "predictor") %>%
  arrange(desc(vif))
print(collinearity)
save_table(collinearity, out, "descriptive_collinearity")

sessionInfo()
