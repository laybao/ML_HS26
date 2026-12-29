# ==============================================================================
# Project:    Applied Machine Learning and Predictive Modeling 1 - Group Project
# Purpose:    Install all R packages the project needs. Run once per computer,
#             before any other script. Packages already installed are skipped.
# ==============================================================================

packages <- c(
  "here", "dplyr", "tidyr", "stringr", "forcats", "foreign",   # data
  "ggplot2", "patchwork",                                      # figures
  "mgcv", "nnet", "e1071", "pROC", "car", "sandwich", "lme4",  # Objective 1
  "lmtest", "MASS", "AER",                                     # Objectives 3 and 4
  "knitr", "rmarkdown", "kableExtra"                           # reports
)

is_installed <- function(p) nzchar(system.file(package = p))

missing <- packages[!sapply(packages, is_installed)]
if (length(missing) > 0) install.packages(missing)

# Check
still_missing <- packages[!sapply(packages, is_installed)]
if (length(still_missing) == 0) {
  message("All packages are installed.")
} else {
  message("Could not install: ", paste(still_missing, collapse = ", "))
}
