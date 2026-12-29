# ==============================================================================
# Project:    Applied Machine Learning and Predictive Modeling 1 - Group Project
# Purpose:    Shared helpers for the R analysis scripts (R version of helpers.py)
# ==============================================================================
# Convention for all objectives, in R and in Python:
#   - each script writes its results to Reports/<name>/
#   - tables are .csv files, figures are .png files
#   - file names start with the objective, e.g. obj1_auc.csv, obj3_*.csv
# The .qmd files only read these files, so it does not matter which language
# produced them.

library(dplyr)
library(ggplot2)
library(here)

DATA    <- here("Analysis data")
REPORTS <- here("Reports")

load_climbers    <- function() readRDS(file.path(DATA, "climbers.rds"))
load_expeditions <- function() readRDS(file.path(DATA, "expeditions.rds"))

# Folder for the results of one objective; created if it does not exist
output_dir <- function(name) {
  dir <- file.path(REPORTS, name)
  dir.create(dir, showWarnings = FALSE, recursive = TRUE)
  dir
}

save_table <- function(df, dir, name) {
  write.csv(df, file.path(dir, paste0(name, ".csv")), row.names = FALSE,
            na = "")
  invisible(df)
}

# Figure size as in the Objective 3 and 4 chapters: 7.5 inches wide, 300 dpi
save_figure <- function(plot, dir, name, width = 7.5, height = 3.6) {
  ggsave(file.path(dir, paste0(name, ".png")), plot,
         width = width, height = height, dpi = 300, bg = "white")
  invisible(plot)
}

# Figure style as in the Objective 3 and 4 chapters
col_group <- c("Member" = "#1f77b4", "Hired staff" = "#d62728")
col_main  <- "#1f77b4"
col_light <- "#cfe0f1"
theme_report <- theme_minimal(base_size = 12) +
  theme(legend.position = "bottom")

# ---- For the .qmd files ----
# Read saved results, whatever language made them
read_result <- function(dir, name) {
  read.csv(file.path(REPORTS, dir, paste0(name, ".csv")), check.names = FALSE,
           fileEncoding = "UTF-8")
}
figure_path <- function(dir, name) file.path(REPORTS, dir, paste0(name, ".png"))

# Table style as in the Objective 3 and 4 chapters. Not defined again if the
# report already has its own nice_table().
if (!exists("nice_table")) {
  nice_table <- function(df, caption = NULL, digits = 2, ...) {
    knitr::kable(df, format = "html", caption = caption, digits = digits,
                 format.args = list(big.mark = "\u2019"), row.names = FALSE, ...) |>
      kableExtra::kable_styling(
        bootstrap_options = c("striped", "hover", "condensed"),
        full_width = FALSE)
  }
}

# Numbers in text and tables
fmt_big <- function(x) format(x, big.mark = "\u2019", trim = TRUE)   # 58078 as 58'078
est_ci <- function(est, lower, upper, digits = 2) {                  # 0.71 (0.70-0.72)
  f <- paste0("%.", digits, "f")
  sprintf(paste0(f, " (", f, "\u2013", f, ")"), est, lower, upper)
}
fmt_p <- function(p) ifelse(p < 0.001, "<0.001", sprintf("%.3f", p))

# Automatic table and figure numbers, such as "Table 2.1." and "Figure 2.1."
# Each .qmd calls start_chapter() once, with the chapter number to use when it is
# rendered alone and when it is part of the joint report. The counters go up by
# one with every caption, so a new table or figure renumbers the ones after it.
start_chapter <- function(alone, in_report = alone) {
  included <- isTRUE(getOption("report.included"))
  chapter <- if (included) getOption("report.chapter", in_report) else alone
  # go on counting if an earlier part of the report already started this chapter
  if (included && identical(as.numeric(getOption("report.number", -1)), as.numeric(chapter))) {
    return(invisible())
  }
  options(report.number = chapter, report.tables = 0, report.figures = 0)
}
# Links in the text, such as "[Table 2.2](#table-continuous)", also to a table or
# figure further down: right after start_chapter(), each .qmd lists the ids of its
# tables and figures in the order of the page with set_labels(). In the text, use
# ref_tab("continuous") and ref_fig("continuous"). A caption with another id than
# the next one on the list stops the report, so the numbers are always right.
set_labels <- function(tables = character(), figures = character()) {
  number <- function(ids, counter) {
    setNames(paste0(getOption("report.number"), ".",
                    getOption(counter, 0) + seq_along(ids)), ids)
  }
  options(report.table.ids = number(tables, "report.tables"),
          report.figure.ids = number(figures, "report.figures"))
}
ref_to <- function(id, option, word) {
  n <- getOption(option)[id]
  if (is.na(n)) stop("Not in set_labels(): ", id)
  sprintf("[%s %s](#%s-%s)", word, n, tolower(word), id)
}
ref_tab <- function(id) ref_to(id, "report.table.ids", "Table")
ref_fig <- function(id) ref_to(id, "report.figure.ids", "Figure")
check_label <- function(id, number, option) {
  if (!is.null(id) && !identical(unname(getOption(option)[id]), number)) {
    stop("The order in set_labels() does not match the page: ", id, " is number ", number)
  }
}
tab_cap <- function(text, id = NULL) {
  options(report.tables = getOption("report.tables", 0) + 1)
  number <- paste0(getOption("report.number"), ".", getOption("report.tables"))
  check_label(id, number, "report.table.ids")
  label <- sprintf("<strong>Table %s.</strong>", number)
  if (!is.null(id)) label <- sprintf("<span id=\"table-%s\">%s</span>", id, label)
  paste(label, text)
}
fig_cap <- function(text, id = NULL) {
  options(report.figures = getOption("report.figures", 0) + 1)
  number <- paste0(getOption("report.number"), ".", getOption("report.figures"))
  check_label(id, number, "report.figure.ids")
  if (is.null(id)) return(sprintf("**Figure %s.** %s", number, text))
  sprintf("[**Figure %s.**]{#figure-%s} %s", number, id, text)
}

# Path of a file in Scripts/. A number in front of the name is allowed, so
# "descriptive.R" also finds "01_descriptive.R".
find_script <- function(name) {
  files <- list.files(here("Scripts"))
  hit <- files[sub("^[0-9]+[_-]", "", files) == sub("^[0-9]+[_-]", "", name)]
  if (length(hit) == 0) stop("No file called ", name, " in ", here("Scripts"))
  if (length(hit) > 1) stop("More than one version of ", name, " in Scripts/: ",
                            paste(hit, collapse = ", "), ". Keep only one.")
  here("Scripts", hit)
}

# Code of one section of an analysis script (from its "# ==== title" line to the
# next one), to show it in the report without running it again
script_section <- function(script, title) {
  code <- readLines(find_script(script), encoding = "UTF-8")
  heads <- grep("^# ====", code)
  start <- heads[startsWith(code[heads], paste("# ====", title))]
  if (length(start) != 1) stop("Section not found in ", script, ": ", title)
  end <- min(heads[heads > start], length(code) + 1) - 1
  code <- code[start:end]
  code[seq_len(max(which(nzchar(code))))]
}

# Adds a .qmd file as a chapter to the joint report (R Markdown or Quarto): the
# header (YAML) is dropped and the rest is knitted as part of the report. Section
# numbers come from the report. For table and figure numbers, give the chapter
# number if it is not the usual one, e.g. include_chapter("01_descriptive.qmd", 4).
include_chapter <- function(qmd, chapter = NULL) {
  old <- options(report.included = TRUE, report.chapter = chapter)
  on.exit(options(old))
  text <- readLines(find_script(qmd), encoding = "UTF-8")
  yaml <- which(text == "---")[1:2]
  chapter <- knitr::knit_child(text = text[-(yaml[1]:yaml[2])], quiet = TRUE,
                               envir = new.env(parent = globalenv()))
  # the comment keeps the next heading of the report apart from this chapter
  knitr::asis_output(paste0("\n\n", chapter, "\n\n<!-- end of chapter -->\n\n"))
}
