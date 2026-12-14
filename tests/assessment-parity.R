# Run from the repo root with FReD 1b60723 installed.
# Rscript tests/assessment-parity.R [data/explorer-data.json]
library(FReD)
library(jsonlite)
path <- commandArgs(trailingOnly = TRUE)
d <- if (length(path)) fromJSON(path[1])$studies else load_fred_data()
inputs <- d[c("es_o", "n_o", "es_r", "n_r", "reported_success", "result")]
coded <- d[grep("^pval_(type|value|tails)_[or]$", names(d))]
criteria <- c("significance_r", "significance_agg", "consistency_ci", "consistency_pi",
              "homogeneity", "homogeneity_significance", "small_telescopes", "reported_success")
cases <- list()
for (alpha in c(.05, .01, .1)) {
  for (criterion in criteria) {
    for (use_coded in if (criterion %in% c("significance_r", "homogeneity_significance")) c(FALSE, TRUE) else FALSE) {
      args <- c(as.list(inputs), list(criterion = criterion, alpha = alpha))
      if (use_coded) args <- c(args, as.list(coded))
      res <- do.call(assess_replication_outcome, args)
      cases[[length(cases) + 1]] <- list(
        alpha = alpha, criterion = criterion, coded = use_coded,
        expected = res[c("outcome", "outcome_report")]
      )
    }
  }
}
file <- tempfile(fileext = ".json")
write_json(list(studies = cbind(inputs, coded), cases = cases), file,
           digits = NA, auto_unbox = TRUE, na = "null")
status <- system2("node", c("tests/assessment.test.js", shQuote(file)))
unlink(file)
quit(status = status)
