# scan-common.R
#
# Helpers shared by the corpus scans in this directory.
#
# WHY THIS FILE EXISTS. `imputation-method-scan.R` and
# `imputation-callsite-scan.R` both report STUDY counts, and those counts are
# only comparable if both scans agree on what a study is. Two copies of
# `study_of()` would be two definitions that drift, and the drift would present
# as a disagreement between the scans rather than as a defect in either. One
# definition, sourced by both.
#
# Nothing here reads or writes study data. `source()` this; it defines
# functions and does not run a scan.

# ---- guard ------------------------------------------------------------------
# Check BEFORE any traversal: the walk is the expensive part, and discovering a
# missing package after an hour of it is the failure this guard prevents.
#
# ⚠️ Do NOT say "not installed". requireNamespace() returns FALSE for ANY load
# failure -- absent, broken, or built by a newer R than this one -- and cannot
# tell them apart. A server carrying several R versions makes the last of those
# the likely case, and it is the one a bare "not installed" sends the reader
# hunting in the wrong direction: the library path carries <major>.<minor>, so
# R 4.4 and R 4.6 cannot share one.
require_hvtiRutilities <- function() {
  if (requireNamespace("hvtiRutilities", quietly = TRUE)) return(invisible(TRUE))
  stop("hvtiRutilities could not be loaded -- it defines what a study is, and ",
       "without it the study counts cannot reconcile with the census.\n",
       "  This R:      ", R.version.string, "\n",
       "  R_HOME:      ", R.home(), "\n",
       "  libPaths:    ", paste(.libPaths(), collapse = "\n               "), "\n",
       "It may be absent, or present but built by a different R than this one. ",
       "Check the library paths above before installing anything.",
       call. = FALSE)
}

taxonomy_folders <- function() {
  require_hvtiRutilities()
  unique(hvtiRutilities::hvti_taxonomy()$folder)
}

# ---- root -------------------------------------------------------------------
# path.expand() FIRST: list.files() expands a tilde root but returns expanded
# paths, so an unexpanded root would misalign substring() by a constant and
# leave fragments of the root path inside every study label. Then strip
# trailing slashes ONCE -- comparing against normalizePath() instead silently
# no-ops under a symlinked or automounted root (very plausible for a share),
# which would collapse every study to one id with no error.
normalise_root <- function(root) {
  root <- path.expand(root)
  if (!dir.exists(root)) stop("root not found: ", root, call. = FALSE)
  sub("/+$", "", root)
}

# ---- study attribution ------------------------------------------------------
# A STUDY IS THE DIRECTORY HOLDING A TAXONOMY FOLDER, and the nearest such
# ancestor wins. This is hvtiRutilities' definition (R/job_census.R:1-12) and
# the one that produced the census counts these scans reconcile against.
#
# ⚠️ An earlier draft took the first two path components as "<tree>/<study>".
# Measured against the real share, taxonomy folders sit at three depths (28,
# 812 and 2743 directories at depths 3, 4 and 5 below /studies), so that draft
# would have misattributed over 99% of the corpus to subject areas rather than
# studies -- and still emitted a clean-looking result.
study_of_factory <- function(root, folders) {
  function(paths) {
    # substring(), not sub(): `root` is a path, not a regex, and a directory
    # named "study (copy)" or "v1.2+" carries metacharacters that would match
    # the wrong thing while still looking like it worked.
    # iconv() first: ONE Latin-1 filename anywhere on the share makes
    # substring() abort with "invalid multibyte string" -- after the whole
    # traversal, for zero output.
    paths <- iconv(paths, "", "UTF-8", sub = "byte")
    rel   <- substring(paths, nchar(root) + 2L)
    parts <- strsplit(rel, "/", fixed = TRUE)
    vapply(parts, function(p) {
      dirs <- utils::head(p, -1L)              # only directories can be a folder
      hits <- which(dirs %in% folders)
      if (!length(hits)) return(NA_character_) # unplaced: no taxonomy ancestor
      i <- max(hits)                           # nearest to the file
      if (i == 1L) "." else paste(dirs[seq_len(i - 1L)], collapse = "/")
    }, character(1))
  }
}

# ---- SAS lexing -------------------------------------------------------------
# SAS is case-insensitive and free-form: a statement may wrap lines, so match
# against the whole file with newlines collapsed to spaces, and split on ';' to
# keep one statement's options from bleeding into the next.
statements <- function(txt) {
  one <- paste(txt, collapse = " ")
  one <- gsub("/\\*.*?\\*/", " ", one)          # strip /* block comments */
  one <- tolower(gsub("[[:space:]]+", " ", one))
  st  <- strsplit(one, ";", fixed = TRUE)[[1]]
  # SAS `* ... ;` and macro `%* ... ;` comments end at the semicolon, so after
  # the split each is its own element. Drop them. Without this a commented-out
  # or historical `* proc standard replace;` -- ordinary in a 30-year corpus --
  # counts as if it had run, and in one direction only.
  st[!grepl("^ *%?\\*", st)]
}

# ⚠️ suppressWarnings(), not just tryCatch(error=). A file that disappears
# between the listing and the read -- a broken symlink, or a directory changing
# under a two-hour traversal -- raises a WARNING from file(), not an error, so
# tryCatch's error handler never sees it and R prints it. The warning text
# CONTAINS THE FULL PATH, which is a study identifier, and the scans' contract
# says the console echoes the root and nothing below it. Observed in the
# 2026-09-05 run, which printed one study path.
#
# Unreadable files are counted by the caller via `.scan_unreadable`, so they are
# reported as a number rather than vanishing silently.
.scan_unreadable <- new.env(parent = emptyenv())
.scan_unreadable$n <- 0L

read_statements <- function(path) {
  txt <- suppressWarnings(
    tryCatch(readLines(path, warn = FALSE, encoding = "latin1"),
             error = function(e) NULL))
  if (is.null(txt)) {
    .scan_unreadable$n <- .scan_unreadable$n + 1L
    return(NULL)
  }
  if (!length(txt)) return(NULL)
  statements(txt)
}

# How many files could not be read at all. Report it: a scan that silently
# skips files reports a smaller corpus than it walked and says nothing.
unreadable_count <- function() .scan_unreadable$n

# ---- the definition population ----------------------------------------------
# WHICH FILES COUNT AS HOLDING A MACRO DEFINITION.
#
# ⚠️ Every imputation scan originally took its definitions from files NAMED
# `^(imputsub|mult_imput)`, on the assumption that a macro is defined in a file
# named after it. `macro-drift-scan.R` refuted that on 2026-09-06: it counts
# 1,555 copies of `mult_imput` across all 227,783 `.sas` files where the
# stem-matched population holds 423. The definitions were under-scoped by
# roughly four, and the assumption was a filename pattern treated as a fact.
#
# Three scopes, named so a result says which it used:
#
#   stems   files named after the stems. The original scope. Fast, and a LOWER
#           BOUND on the definitions that exist.
#   study   every .sas inside the studies that carry a stem-matched file.
#   corpus  every .sas under the root. Complete, and the only scope whose
#           per-macro counts are counts rather than lower bounds.
#
# ⚠️ `corpus` reads every .sas under the root. That is 227,783 files on
# `/studies`, roughly an hour, so it is not the default: changing a default
# silently would make new results incomparable with committed ones without
# saying so. Pass `--defs-scope corpus` and the provenance records it.
definition_files <- function(root, stem_re, scope = "stems", study_files = NULL) {
  scope <- match.arg(scope, c("stems", "study", "corpus"))
  if (identical(scope, "study")) {
    if (is.null(study_files)) stop("scope 'study' needs study_files", call. = FALSE)
    return(study_files)
  }
  pat <- if (identical(scope, "corpus")) "\\.sas$" else paste0(stem_re, ".*\\.sas$")
  list.files(root, pattern = pat, recursive = TRUE, full.names = TRUE,
             ignore.case = TRUE, no.. = TRUE)
}

# ---- SAS macro headers and calls --------------------------------------------
# Shared because BOTH scans have to agree on what counts as passing an argument.
# ⚠️ They did not: the reconcile scan recognised only `name = value` and counted
# a POSITIONAL argument as though the call had omitted it, which inflated its
# default-reliance tallies. One implementation, so the two cannot drift again.

# `%macro name(p1=, p2=5)` -> name, and the parameters IN ORDER with defaults.
# Order matters because a call may pass arguments positionally.
parse_macro_header <- function(s) {
  m <- regmatches(s, regexec("^ *%macro +([a-z0-9_]+) *(\\((.*)\\))? *$", s))[[1]]
  if (!length(m)) return(NULL)
  name <- m[2]
  body <- if (length(m) >= 4L) m[4] else ""
  params <- character(0); defaults <- list()
  if (nzchar(body)) {
    for (p in strsplit(body, ",", fixed = TRUE)[[1]]) {
      p <- trimws(p)
      if (!nzchar(p)) next
      kv <- regmatches(p, regexec("^([a-z0-9_]+) *(= *(.*))?$", p))[[1]]
      if (!length(kv)) next
      params <- c(params, kv[2])
      d <- if (length(kv) >= 4L) trimws(kv[4]) else ""
      defaults[[kv[2]]] <- if (nzchar(d)) d else NA_character_
    }
  }
  list(name = name, params = params, defaults = defaults)
}

# `key=value` arguments of a macro call, plus positional values in order.
parse_call_args <- function(argstr) {
  kw <- list(); pos <- character(0)
  for (a in strsplit(argstr, ",", fixed = TRUE)[[1]]) {
    a <- trimws(a)
    if (!nzchar(a)) next
    kv <- regmatches(a, regexec("^([a-z0-9_]+) *= *(.*)$", a))[[1]]
    if (length(kv) == 3L) kw[[kv[2]]] <- trimws(kv[3]) else pos <- c(pos, a)
  }
  list(kw = kw, pos = pos)
}

# The value a call supplies for one parameter, or NULL if it supplies none.
#
# ⚠️ POSITIONAL ARGUMENTS COUNT EVEN WHEN KEYWORD ARGUMENTS ARE ALSO PRESENT.
# An earlier version in three separate scans gated the positional lookup on the
# call having NO keyword arguments, so `%m(w, 30, seed=7)` -- valid SAS, since
# positional arguments must simply precede keyword ones -- discarded the `30`
# and reported the parameter as omitted. That moves a call off the "states its
# value" route and onto an inferred one, and can change the value reported.
#
# `params` is the declared parameter list, in order. It may be a LIST of such
# vectors, for a macro whose copies disagree about the order: the earliest
# position any copy gives the parameter wins, because a call does not say which
# copy it resolved against.
arg_value <- function(a, pname, params) {
  if (is.null(pname) || is.na(pname)) return(NULL)
  v <- a$kw[[pname]]
  if (!is.null(v)) return(v)
  if (!is.list(params)) params <- list(params)
  idx <- suppressWarnings(min(unlist(lapply(params, function(p) match(pname, p))),
                              na.rm = TRUE))
  if (is.finite(idx) && length(a$pos) >= idx) return(a$pos[[idx]])
  NULL
}

# ---- SAS macro variables ----------------------------------------------------
# Shared for the same reason as the parsers above: a second scan needed them,
# and reimplementing is how the two drifted the first time.

# One `%let name = value;` statement, or NULL.
parse_let <- function(s) {
  m <- regmatches(s, regexec("^ *%let +([a-z0-9_]+) *= *(.*?) *$", s))[[1]]
  if (length(m) == 3L) list(name = m[2], value = m[3]) else NULL
}

# `%let` occurrences in a set of statements, later assignments winning.
#
# ⚠️ ORDER-BLIND, and only safe where order cannot matter. A file that reassigns
# a macro variable between two calls --
#
#     %let n = 5;  %mult_imput(nimpute=&n);
#     %let n = 10; %mult_imput(nimpute=&n);
#
# -- resolves BOTH calls to 10 under this function, silently. Pass 2 therefore
# does NOT use it: it walks the statements in order and resolves each call
# against the assignments that precede it. This remains for macro BODIES, where
# there is one binding site and no call sequence to interleave with.
let_map <- function(st) {
  out <- list()
  for (l in grep("^ *%let ", st, value = TRUE)) {
    p <- parse_let(l)
    if (!is.null(p)) out[[p$name]] <- p$value
  }
  out
}

# Resolve an expression to an integer, following &references through a chain of
# lookups. Bounded depth: SAS macro variables can be self-referential, and an
# unbounded walk over a thirty-year corpus will find a cycle.
resolve <- function(expr, lookups, depth = 0L) {
  if (is.null(expr) || is.na(expr) || !nzchar(expr) || depth > 6L) return(NA_integer_)
  e <- gsub("[ %]", "", expr)
  if (grepl("^[0-9]+$", e)) return(as.integer(e))
  if (!grepl("^&+[a-z0-9_]+$", e)) return(NA_integer_)
  nm <- sub("^&+", "", e)
  for (L in lookups) {
    if (!is.null(L[[nm]])) return(resolve(L[[nm]], lookups, depth + 1L))
  }
  NA_integer_
}

# ---- output -----------------------------------------------------------------
# Minimal JSON writer so the scans need no packages.
#
# ⚠️ BACKSLASHES MUST BE ESCAPED. The dwpull census was the first scan to emit
# one (its own file pattern, `dw_?pull[^/]*\\.sas$`), and `\.` is not a legal
# JSON escape, so the whole file failed to parse while still reading fine by
# eye. Escape the backslash before anything else is substituted.
json_esc <- function(x) gsub("\\", "\\\\", x, fixed = TRUE)
to_json <- function(x, ind = 0) {
  pad <- strrep(" ", ind)
  if (is.null(x) || (length(x) == 1 && is.na(x) && !is.character(x))) return("null")
  if (is.list(x)) {
    if (!length(x)) return("{}")
    # ⚠️ An UNNAMED list is a JSON ARRAY. Emitting it as an object gave every
    # element the key "" -- valid-looking text that a parser collapses to a
    # single entry, so a five-row worksheet read back as one. The file stayed
    # human-readable, which is why it went unnoticed, and the regression test
    # matched raw text rather than parsing.
    if (is.null(names(x))) {
      items <- vapply(x, function(el) paste0(pad, "  ", to_json(el, ind + 2)),
                      character(1))
      return(paste0("[\n", paste(items, collapse = ",\n"), "\n", pad, "]"))
    }
    nm <- names(x)
    items <- vapply(seq_along(x), function(i) {
      paste0(pad, "  \"", json_esc(nm[i]), "\": ", to_json(x[[i]], ind + 2))
    }, character(1))
    return(paste0("{\n", paste(items, collapse = ",\n"), "\n", pad, "}"))
  }
  if (is.character(x)) return(paste0("\"", gsub("\"", "'", json_esc(x)), "\""))
  if (is.logical(x))   return(if (isTRUE(x)) "true" else "false")
  if (is.na(x))        return("null")
  format(x, scientific = FALSE)
}

# ---- the lexer ----------------------------------------------------------------
# 🔴 THIS RUNS BEFORE ANYTHING ELSE TOUCHES THE TEXT. A character-level pass,
# because a regex cannot tell a quote inside a comment from a quote opening a
# string, and the template itself has an apostrophe in a `*` comment.
#
# Drops `/* */` block comments, `* ... ;` and `%* ... ;` statement comments, and
# `--` T-SQL line comments. Replaces each quoted string (with SAS's doubled-quote
# escape) by a numbered placeholder; the contents are returned separately only
# so the caller can classify connection strings, and are then discarded.
#
# ⚠️ Limits: macro quoting such as `%str(%')` is not understood, and an
# unbalanced quote masks the rest of the file. Both err toward masking more.
sas_lex <- function(txt) {
  s <- paste(enc2utf8(txt), collapse = "\n")
  ch <- strsplit(s, "", fixed = TRUE)[[1]]
  n <- length(ch)
  if (!n) {
    return(list(text = "", strings = character(0)))
  }
  nxt <- c(ch[-1], "")
  ws <- grepl("^[[:space:]]$", ch)
  close_block <- which(ch == "*" & nxt == "/")
  semis <- which(ch == ";")
  nls <- which(ch == "\n")
  quotes <- list("'" = which(ch == "'"), "\"" = which(ch == "\""))
  first_after <- function(v, i) {
    v <- v[v > i]
    if (length(v)) v[[1]] else NA_integer_
  }

  out <- character(n)
  k <- 0L
  strs <- character(0)
  i <- 1L
  at_start <- TRUE
  while (i <= n) {
    c1 <- ch[[i]]
    c2 <- nxt[[i]]
    if (c1 == "/" && c2 == "*") {
      j <- first_after(close_block, i + 1L)
      i <- if (is.na(j)) n + 1L else j + 2L
      k <- k + 1L
      out[k] <- " "
      next
    }
    if (c1 == "'" || c1 == "\"") {
      qp <- quotes[[c1]]
      j <- i
      repeat {
        j <- first_after(qp, j)
        if (is.na(j)) {
          j <- n + 1L
          break
        }
        if (j < n && ch[[j + 1L]] == c1) {
          j <- j + 1L
          next
        } # doubled quote
        break
      }
      body <- if (j - 1L >= i + 1L) paste(ch[(i + 1L):(j - 1L)], collapse = "") else ""
      strs <- c(strs, body)
      k <- k + 1L
      out[k] <- paste0(" __s", length(strs), "__ ")
      at_start <- FALSE
      i <- j + 1L
      next
    }
    if (at_start && (c1 == "*" || (c1 == "%" && c2 == "*"))) {
      j <- first_after(semis, i)
      i <- if (is.na(j)) n + 1L else j + 1L
      k <- k + 1L
      out[k] <- " "
      next
    }
    if (c1 == "-" && c2 == "-") {
      j <- first_after(nls, i)
      i <- if (is.na(j)) n + 1L else j
      next
    }
    if (c1 == ";") at_start <- TRUE else if (!ws[[i]]) at_start <- FALSE
    k <- k + 1L
    out[k] <- c1
    i <- i + 1L
  }
  list(text = paste(out[seq_len(k)], collapse = ""), strings = strs)
}
