#!/usr/bin/env Rscript
#' Process FReD Data for Static Explorer App
#'
#' This script converts the FReD dataset to JSON format for the static web app.
#' It pre-computes all replication outcomes for each success criterion.
#'
#' Usage: Rscript process-explorer-data.R [output_dir]

# Capture caller-supplied env vars before FReD::.onLoad() sets its own defaults
# (FReD defaults to FRED_OFFLINE=TRUE and an OSF FRED_DATA_URL).
FRED_DATA_URL_DEFAULT <- "https://raw.githubusercontent.com/forrtproject/FReD-data/refs/heads/main/output/FReD.xlsx"
caller_fred_offline <- Sys.getenv("FRED_OFFLINE", unset = NA_character_)
caller_fred_url <- Sys.getenv("FRED_DATA_URL", unset = "")
fred_url <- if (nzchar(trimws(caller_fred_url))) trimws(caller_fred_url) else FRED_DATA_URL_DEFAULT
Sys.setenv(FRED_DATA_URL = fred_url)

library(FReD)
library(dplyr)
library(jsonlite)

# Use live online FReD data unless the caller explicitly requested offline mode
use_offline <- identical(toupper(trimws(caller_fred_offline)), "TRUE")
if (!use_offline) {
  use_FReD_offline(FALSE)
}

# Configuration
OUTPUT_DIR <- commandArgs(trailingOnly = TRUE)[1]
if (is.na(OUTPUT_DIR)) {
  OUTPUT_DIR <- "../data"
}

cat("Processing FReD data for static Explorer app...\n")
cat("Output directory:", OUTPUT_DIR, "\n")

# Ensure output directory exists
if (!dir.exists(OUTPUT_DIR)) {
  dir.create(OUTPUT_DIR, recursive = TRUE)
}

# Load FReD data using the package function
cat("Loading FReD data...\n")
if (!use_offline) {
  # Download and verify the live FReD workbook explicitly before calling load_fred_data().
  # FReD::read_fred() catches download/read errors and silently falls back to the
  # bundled package snapshot; failing fast here ensures CI carries forward the last
  # verified Release bundle rather than publishing stale snapshot data.
  tmp_fred_xlsx <- tempfile(fileext = ".xlsx")
  df <- tryCatch({
    cat("Downloading live FReD dataset from:", fred_url, "\n")
    dl_status <- utils::download.file(fred_url, tmp_fred_xlsx, mode = "wb", quiet = FALSE)
    if (!identical(as.integer(dl_status), 0L) || !file.exists(tmp_fred_xlsx) || file.info(tmp_fred_xlsx)$size == 0) {
      stop("Failed to download live FReD dataset from ", fred_url)
    }
    # Verify workbook is readable before handing off to FReD::load_fred_data()
    probe_df <- openxlsx::read.xlsx(tmp_fred_xlsx, sheet = 1, rows = 1:5)
    if (!is.data.frame(probe_df) || nrow(probe_df) == 0) {
      stop("Downloaded FReD workbook appears empty or unreadable: ", tmp_fred_xlsx)
    }
    load_fred_data(data = tmp_fred_xlsx, verbose = TRUE)
  }, finally = {
    if (file.exists(tmp_fred_xlsx)) unlink(tmp_fred_xlsx)
  })
} else {
  cat("Using FReD offline mode (FRED_OFFLINE=TRUE)\n")
  df <- load_fred_data(verbose = TRUE)
}

cat("Loaded", nrow(df), "studies\n")

# Define success criteria to pre-compute
CRITERIA <- c(
  "significance_agg",
  "consistency_ci",
  "consistency_pi",
  "homogeneity",
  "homogeneity_significance",
  "small_telescopes"
)

# Keep default outcomes for existing JSON consumers. Only replication
# significance uses coded p-values in the Explorer.
outcomes <- setNames(lapply(CRITERIA, function(criterion) {
  assess_replication_outcome(df$es_o, df$n_o, df$es_r, df$n_r, criterion)
}), CRITERIA)

# Build the JSON structure
cat("\nBuilding JSON structure...\n")

# Define directional effect types (can detect reversals)
DIRECTIONAL_ES_TYPES <- c(
  "r", "d", "g", "t", "z", "test statistic", "b", "beta",
  "odds ratio", "mean difference", "median difference", "percentage difference",
  "phi", "OR", "hedges' g", "Cohen's d", "dz", "Cohen's dz", "d_sample (dep)",
  "b (unstd)", "beta (std)", "partial r", "partial correlation",
  "semipartial correlation", "rho (spearman's rank cor)", "Wilcoxon r",
  "log_odds_ratio", "hazard ratio", "path_coefficient"
)

# Direction is assessable only when BOTH original and replication use directional
# effect size types and both common-metric effect sizes are available.
is_direction_assessable <- function(es_type_o, es_type_r, es_o, es_r) {
  directional_lower <- tolower(DIRECTIONAL_ES_TYPES)
  !is.na(es_type_o) &
    tolower(as.character(es_type_o)) %in% directional_lower &
    !is.na(es_type_r) &
    tolower(as.character(es_type_r)) %in% directional_lower &
    !is.na(es_o) & !is.na(es_r)
}

# Safely coerce character/factor/numeric values to numeric (avoids factor level codes)
safe_as_numeric <- function(x) {
  if (is.factor(x)) x <- as.character(x)
  suppressWarnings(as.numeric(x))
}

# Select and rename columns for the static app
# Note: FReD uses ref_o, doi_o, n_o etc. for original columns
studies <- df %>%
  mutate(
    id = row_number(),
    # Keep original year if available, extract from reference if not
    orig_year_calc = if_else(
      is.na(orig_year),
      as.numeric(stringr::str_extract(ref_o, "\\b(19|20)\\d{2}\\b")),
      as.numeric(orig_year)
    ),
    # Preserve journal from FReD (populated from journal_o); only fall back to regex if missing
    orig_journal_calc = if_else(
      !is.na(orig_journal) & trimws(as.character(orig_journal)) != "",
      gsub("&amp;", "&", trimws(as.character(orig_journal)), fixed = TRUE),
      stringr::str_extract(ref_o, "(?<=\\. )[^.]+(?=,? \\d{4})")
    ),
    pval_value_o_num = safe_as_numeric(pval_value_o),
    pval_value_r_num = safe_as_numeric(pval_value_r),
    # Determine if direction is assessable for this entry
    direction_assessable = is_direction_assessable(es_type_o, es_type_r, es_o, es_r)
  ) %>%
  transmute(
    id,
    description,
    ref_o,
    ref_r,
    doi_o,
    doi_r,
    url_r,
    study_o,
    study_r,
    es_o = es_o,
    es_r = es_r,
    es_type_o,
    n_o,
    n_r,
    ci_lower_o = ci.lower_o,
    ci_upper_o = ci.upper_o,
    ci_lower_r = ci.lower_r,
    ci_upper_r = ci.upper_r,
    p_o = p_value_o,
    p_r = p_value_r,
    pval_value_o = pval_value_o_num,
    pval_type_o,
    pval_tails_o,
    pval_value_r = pval_value_r_num,
    pval_type_r,
    pval_tails_r,
    power_r,
    source = NA_character_,  # No dedicated source project field in current data
    orig_year = orig_year_calc,
    orig_journal = orig_journal_calc,
    discipline,
    validated = !is.na(contributors),  # Validated if has contributors
    tags,
    contributors,
    result,
    result2,
    claim_text_o,
    direction_assessable
  )

# Keep the Explorer's significance-only classification when a reversal
# cannot be checked. Use the package's coded bounds, tails and fallback.
sig_o <- FReD:::resolve_significance(df$es_o, df$n_o, df$pval_value_o, df$pval_type_o, df$pval_tails_o)
sig_r <- FReD:::resolve_significance(df$es_r, df$n_r, df$pval_value_r, df$pval_type_r, df$pval_tails_r)
reversed <- studies$direction_assessable & sign(df$es_o) * sign(df$es_r) < 0
outcomes$significance_r <- tibble(
  outcome = case_when(
    !sig_o ~ "OS not significant",
    is.na(sig_o) | is.na(sig_r) ~ NA_character_,
    !sig_r | reversed ~ "failure",
    TRUE ~ "success"
  ),
  outcome_detailed = if_else(sig_o & sig_r & reversed, "failure (reversal)", outcome),
  outcome_report = outcome_detailed
)

studies$outcomes <- lapply(seq_len(nrow(df)), function(i) {
  lapply(outcomes, function(x) as.list(x[i, ]))
})
studies$reported_success <- df$reported_success

sources <- c("All studies", sort(unique(df$source[!is.na(df$source)])))

# Build success criteria metadata
success_criteria_meta <- list(
  significance_r = list(
    label = "Significance of Replication",
    shortLabel = "Significance (Rep)",
    hasOSNotSignificant = TRUE,
    note = "Both studies must be significant. A reversal counts as a failure when direction can be assessed. We double p-values identified as one-tailed and use two-sided tests from r and N when reported values are missing or inconclusive.",
    hasDynamicReversalNote = TRUE
  ),
  significance_agg = list(
    label = "Aggregated Significance",
    shortLabel = "Aggregated Sig",
    hasOSNotSignificant = FALSE,
    note = "We pool correlations on Fisher’s z scale with weights N − 3. The two-sided interval must exclude zero in the original direction. A significant effect in the opposite direction counts as a reversal."
  ),
  consistency_ci = list(
    label = "Consistency with CI",
    shortLabel = "Consistency (CI)",
    hasOSNotSignificant = FALSE,
    note = "The original effect must fall strictly inside the replication’s confidence interval."
  ),
  consistency_pi = list(
    label = "Consistency with PI",
    shortLabel = "Consistency (PI)",
    hasOSNotSignificant = FALSE,
    note = "The replication effect must fall strictly inside the prediction interval based on the original effect and both sample sizes."
  ),
  homogeneity = list(
    label = "Homogeneity",
    shortLabel = "Homogeneity",
    hasOSNotSignificant = FALSE,
    note = "The effects pass when Cochran’s Q test on Fisher’s z scale gives p ≥ α."
  ),
  homogeneity_significance = list(
    label = "Homogeneity & Significance",
    shortLabel = "Homog. & Sig",
    hasOSNotSignificant = TRUE,
    note = "The original effect must be significant in a two-sided test from r and N. Cochran’s Q must give p ≥ α and the pooled effect must be significant in the original direction. Both comparisons use Fisher’s z with weights N − 3."
  ),
  small_telescopes = list(
    label = "Small Telescopes",
    shortLabel = "Small Telescopes",
    hasOSNotSignificant = FALSE,
    note = "In the original direction, the replication effect must reach the effect size that would give the original study 33% power in a one-sided test."
  ),
  reported_success = list(
    label = "Reported Success",
    shortLabel = "Reported",
    hasOSNotSignificant = FALSE,
    note = "Replication success was assessed based on how the replication authors described their results, as coded in the FReD database. Where this coding is missing, the calculated outcome stored in the database is used instead."
  )
)

# Outcome colors (reserve "darkred" strictly for reversals / opposite-direction failures)
outcome_colors <- list(
  success = "#8FBC8F",
  Success = "#8FBC8F",
  failure = "#FF7F7F",
  Failure = "#FF7F7F",
  `failure (reversal)` = "darkred",
  `Failure (reversal)` = "darkred",
  `OS not significant` = "#535353",
  `Not calculable` = "#C8C8C8",
  `not calculable` = "#C8C8C8",
  `success (homogeneous and jointly significantly above 0)` = "#8FBC8F",
  `success (homogeneous and jointly significantly different from 0)` = "#8FBC8F",
  `failure (not homogeneous but jointly significantly above 0)` = "#efa986",
  `failure (not homogeneous but jointly significantly different from 0)` = "#efa986",
  `failure (homogeneous but jointly significant in opposite direction)` = "darkred",
  `failure (not homogeneous and jointly significant in opposite direction)` = "darkred",
  `failure (not homogeneous and not significant)` = "#CD5C5C",
  `failure (homogeneous but not significant)` = "#FF7F7F"
)

# Build final output
output <- list(
  metadata = list(
    generated = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ"),
    version = packageVersion("FReD") %>% as.character(),
    studyCount = nrow(studies),
    sourceCount = length(sources) - 1  # Exclude "All studies"
  ),
  studies = studies,
  sources = I(sources),
  successCriteria = success_criteria_meta,
  outcomeColors = outcome_colors
)

# Write JSON
output_file <- file.path(OUTPUT_DIR, "explorer-data.json")
cat("Writing JSON to:", output_file, "\n")

# Convert to JSON with proper formatting (retain precision for browser-side tests)
json_output <- toJSON(
  output,
  auto_unbox = TRUE,
  na = "null",
  null = "null",
  pretty = FALSE,  # Compact for smaller file size
  digits = NA
)

writeLines(json_output, output_file)

# Report file size
file_size <- file.info(output_file)$size
cat("Output file size:", format(file_size, big.mark = ","), "bytes\n")
cat("Done!\n")
