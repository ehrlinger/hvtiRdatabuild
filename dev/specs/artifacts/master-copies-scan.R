#!/usr/bin/env Rscript
# master-copies-scan.R
#
# How much of the warehouse a master dataset copies, and how many copies of the
# master exist.
#
# WHY. The warehouse-side design brief for data engineering says CORR caches a
# large part of the warehouse in SAS master datasets, several times over. Two
# figures behind that claim were never measured: how much of the warehouse a
# master reproduces, and how many copies of it sit in study folders (about 11
# was said in a meeting and never counted). This scan measures both, and
# answers the open dwpull-census question of whether the template's inner joins
# drop patients.
#
#   Rscript master-copies-scan.R --config master.yml --root /studies
#   Rscript master-copies-scan.R --config master.yml --root /studies \
#     --file-list sas7bdat.list.tsv --headers sas \
#     --sas-dir /studies/general/_development/sas-headers-<master>
#
# --headers sas --sas-dir D reads column names with PROC CONTENTS. Use it on
# the share: haven reads a whole compressed dataset to find its names. SAS runs
# on its own host, so the first run writes D/headers.sas and stops (exit 3);
# run `cd D && sas headers.sas` on the SAS host, then rerun the same command.
# --file-list reads `size<TAB>path` lines, as written by
#   find /studies -type f -iname '*.sas7bdat' -printf '%s\t%p\n'
# in place of walking --root. Paths outside --root are ignored. A list cut short
# (find still running, or stopped) undercounts without a word: wait for the
# find to finish before using it.
#   Rscript master-copies-scan.R --config master.yml --root /studies \
#     --dsn HVI_DW --join-check base_view:child_view:key_column
#
# WHAT IT MEASURES, in three parts:
#
#   A. COPIES (always). Every .sas7bdat under --root (or, with --min-size-ratio,
#      those at least that share of the master's size, plus any with its file
#      name) has its header read. Each is classed as `identical` (same size and
#      MD5 as the master's current build; hashed only when sizes match, and
#      then on a --sample-mb sample of 16 evenly spaced blocks, default 64 MB,
#      so "identical" is identical on that sample), `copy` (holds at least
#      --contain, default 0.8, of the master's columns, whatever it adds),
#      `name_only` (same file name, fewer of its columns) or `unreadable`.
#      CONTAINMENT, not Jaccard: a study's copy adds its own columns and an
#      older build lacks the newest, and Jaccard punished both (2026-12-11:
#      it kept 1 copy of 33 candidates). Copies split into `full_size` (at
#      least --full-size-ratio, default 0.5, of the master's bytes) and
#      `row_subset` (a cohort's rows). Copies in the master's own study (its
#      retained builds) are counted apart from copies in other studies, and
#      all are grouped by fingerprint to count distinct variants. Those two
#      counts, the studies and the years take identical files with copies;
#      `copies`, its bands and its medians take copies alone.
#   B. SOURCE (always). The master's build program, from `build_program` in
#      master.yml, is read for the warehouse objects it names (two- and
#      three-part `dbo` names) and for how it selects from them: `alias.*` or
#      `select *` (whole object) against explicit column lists. It does not
#      follow %include, and counts the %include statements it skipped.
#   C. WAREHOUSE (only with --dsn or --server and --database). For the objects
#      part B found (or, if none, the `sources` in master.yml): their column and
#      row counts from the warehouse catalog and COUNT_BIG(*), how many of the
#      master's column NAMES appear in them (name overlap only: a rename or a
#      reused name defeats it, so it is not lineage), and the share of all view
#      columns in each database those objects hold. Each --join-check
#      `base:child:key` counts base keys with no child row, which is what an
#      inner join drops.
#
# ⚠️ PART B IS A PATTERN READER, NOT A SQL PARSER. Objects reached through a
# libref in a DATA step, a macro variable or an %include are not seen. Read
# its counts as a lower bound.
#
# 🔴 PRIVACY CONTRACT.
#
#   - Only headers are read (`n_max = 0`, or PROC CONTENTS under --headers sas,
#     which is the one to use on a share of compressed datasets), except under --rows, which reads one
#     column of the current build to count its rows. No value is printed or
#     written.
#   - The build program goes through a lexer FIRST that drops comments and
#     every quoted string, so a literal identifier in a WHERE clause never
#     reaches a pattern.
#   - The JSON output holds counts. Object and column NAMES appear in it only
#     under --emit-names, and paths never.
#   - --sas-dir holds the SAS program, the list of every candidate's path, size and time,
#     links to each, the column names of every candidate (unrelated datasets
#     included) and the SAS log. Like --paths-out: under
#     /studies/general/_development, never in a repository.
#   - --paths-out writes an internal TSV of the copies' paths and studies, so
#     they can be found and retired. It names study folders: write it under
#     /studies/general/_development, never into a repository.
#   - `_provenance.root` is "/studies" when that was the root, and
#     "(non-default root)" otherwise.
#
# THE CONSOLE echoes the --root you passed, and counts.

here <- (function() {
  f <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
  if (length(f)) dirname(f[[1]]) else "."
})()
source(file.path(here, "scan-common.R"))

args <- commandArgs(trailingOnly = TRUE)
getarg <- function(flag, default = NULL) {
  i <- match(flag, args)
  if (is.na(i) || i == length(args)) default else args[[i + 1L]]
}
hasflag <- function(flag) flag %in% args

config_path <- getarg("--config")
if (is.null(config_path)) stop("--config <master.yml> is required.", call. = FALSE)
root_arg   <- getarg("--root", "/studies")
outfile    <- getarg("--out", "master-copies.json")
paths_out  <- getarg("--paths-out")
file_list  <- getarg("--file-list")
size_ratio <- suppressWarnings(as.numeric(getarg("--min-size-ratio", "0")))
full_ratio <- suppressWarnings(as.numeric(getarg("--full-size-ratio", "0.5")))
contain_at <- suppressWarnings(as.numeric(getarg("--contain", "0.8")))
# FAIL LOUD before the walk: a mistyped number would otherwise stop the run
# after the header pass, or quietly empty the size classes.
ratio_ok <- function(x, lo, hi) length(x) == 1L && is.finite(x) && x >= lo && x <= hi
if (!ratio_ok(size_ratio, 0, Inf)) stop("--min-size-ratio must be a number >= 0", call. = FALSE)
if (!ratio_ok(full_ratio, 0, Inf)) stop("--full-size-ratio must be a number >= 0", call. = FALSE)
if (!ratio_ok(contain_at, 0, 1) || contain_at == 0) {
  stop("--contain must be a number above 0 and at most 1", call. = FALSE)
}
if ("--near" %in% args) stop("--near is gone: copies are classed by --contain (default 0.8).", call. = FALSE)
sample_mb  <- suppressWarnings(as.numeric(getarg("--sample-mb", "64")))
# A budget under 16 bytes gives empty blocks: every sample would hash alike and
# every collision would pass as identical. Refuse it before the walk.
if (length(sample_mb) != 1L || !is.finite(sample_mb) || sample_mb * 2^20 < 16) {
  stop("--sample-mb must be a number giving at least 16 bytes (16 blocks of one byte)",
       call. = FALSE)
}
headers    <- getarg("--headers", "haven")
if (!headers %in% c("haven", "sas")) stop("--headers takes haven or sas, got: ", headers, call. = FALSE)
sas_dir    <- getarg("--sas-dir")
if (headers == "sas" && is.null(sas_dir)) {
  stop("--headers sas needs --sas-dir <a folder SAS can reach, under /studies>.", call. = FALSE)
}
# Absolute, but symlinks NOT resolved: SAS runs the program from inside
# --sas-dir on another host, so a relative path would point somewhere else,
# and a resolved one (an automount target, say) may not exist there.
# getwd() is the physical directory; the shell's PWD keeps the path as typed.
logical_wd <- local({
  pwd <- Sys.getenv("PWD")
  if (nzchar(pwd) && identical(normalizePath(pwd, mustWork = FALSE), normalizePath(getwd()))) pwd else getwd()
})
abs_path <- function(x) {
  x <- path.expand(x)
  ifelse(startsWith(x, "/"), x, file.path(logical_wd, x))
}
if (!is.null(sas_dir)) {
  sas_dir <- abs_path(sas_dir)
  dir.create(sas_dir, recursive = TRUE, showWarnings = FALSE)
}
emit_names <- hasflag("--emit-names")
count_rows <- hasflag("--rows")
dsn        <- getarg("--dsn")
server     <- getarg("--server")
database   <- getarg("--database")
# Every --join-check, each of which may also carry comma-separated specs.
# Checked here, before the walk, so a malformed spec costs seconds, not an hour.
join_specs <- unlist(strsplit(args[which(args == "--join-check") + 1L], ",", fixed = TRUE))
join_specs <- join_specs[!is.na(join_specs) & nzchar(join_specs)]
for (s in join_specs) {
  if (length(strsplit(s, ":", fixed = TRUE)[[1]]) != 3L) {
    stop("--join-check takes base:child:key, got: ", s, call. = FALSE)
  }
}

require_hvtiRutilities()
for (p in c("haven", "hvtiRdatabuild")) {
  if (!requireNamespace(p, quietly = TRUE)) {
    stop(p, " could not be loaded in ", R.version.string, ". libPaths: ",
         paste(.libPaths(), collapse = ", "), call. = FALSE)
  }
}

# ---- the master ---------------------------------------------------------------
cfg <- hvtiRdatabuild::read_master_config(config_path)
canon <- file.path(cfg$snapshots, cfg$current)
if (!file.exists(canon)) {
  stop("The master's current build is not readable: ", canon,
       "\n  If it is on a network share, check that it is mounted.", call. = FALSE)
}
# haven (ReadStat) finds column names by passing over the file's metadata
# pages; on the share's large masters that meant the whole file (2026-12-11:
# 36 GB for one header, under 2 MB/s). PROC CONTENTS read the same file's
# names in 0.02 s. SAS runs on its own host and R on others, so --headers sas
# is a handoff through --sas-dir: this run writes headers.sas and stops; SAS runs it; the next run reads names.csv. headers.done,
# written by the program's last step, marks a finished SAS run; a program that
# differs from the one this run would write is replaced and its answers dropped. The folder
# names paths: keep it under /studies/general/_development, like --paths-out.
# A tab, newline or carriage return inside a name would shift or split a
# line of the TSV or of headers.paths. Backslash is escaped first, so the
# encoding is one-to-one: decode \\ to a backslash, \t to tab, \n to newline,
# \r to carriage return.
esc <- function(x) {
  for (k in list(c("\\", "\\\\"), c("\t", "\\t"), c("\n", "\\n"), c("\r", "\\r"))) {
    x <- gsub(k[1], k[2], x, fixed = TRUE)
  }
  x
}

sas_headers <- function(paths) {
  f <- function(x) file.path(sas_dir, x)
  q <- function(x) paste0("'", gsub("'", "''", x, fixed = TRUE), "'")
  paths <- abs_path(paths)
  # One master per folder: a loop over configs sharing a --sas-dir would
  # otherwise keep replacing each other's program and never settle.
  if (file.exists(f("headers.paths"))) {
    owner <- readLines(f("headers.paths"), n = 1L, warn = FALSE)
    if (length(owner) && owner != esc(paths[[1]])) {
      stop("--sas-dir ", sas_dir, " holds headers for another master, or for another ",
           "build of this one (", owner, "). Give each config its own --sas-dir, ",
           "or delete this one to start over.", call. = FALSE)
    }
  }
  # SAS takes the member name from the file name, and refuses hyphens,
  # spaces, extra dots, a leading digit or more than 32 characters (about 360
  # of 50,797 files on the share in 2026-12). So SAS reads each file through
  # a link with a plain name, links/fNNNNNN.sas7bdat, which also keeps paths
  # out of the program text.
  links <- f(file.path("links", sprintf("f%06d.sas7bdat", seq_along(paths))))
  # The program resets its own outputs first, so a rerun never appends to an
  # old names.csv or leaves an old headers.done standing while it works.
  # nosyntaxcheck: after one error batch SAS would only syntax-check the rest.
  # work._h is deleted before each file, so a file SAS cannot open never
  # inherits the previous file's names. Names are written as UTF-8.
  # nofmterr: a dataset whose user formats are not loaded (REDCap exports,
  # say) otherwise fails to open: about 1% of the share on 2026-12-11.
  # validvarname=any: a dataset with a column such as 'Enterprise ID'n
  # otherwise fails too.
  prog <- c("options nosyntaxcheck nofmterr validvarname=any nonotes nosource noquotelenmax;",
            sprintf("filename _done %s; data _null_; rc = fdelete('_done'); run; filename _done clear;",
                    q(f("headers.done"))),
            sprintf("data _null_; file %s encoding='utf-8'; run;", q(f("names.csv"))),
            unlist(lapply(seq_along(paths), function(i) c(
              "proc datasets lib=work nolist nowarn; delete _h; quit;",
              sprintf("proc contents data=%s out=work._h(keep=name) noprint; run;", q(links[[i]])),
              sprintf("data _null_; set work._h; file %s mod encoding='utf-8'; put \"%d,\" name; run;",
                      q(f("names.csv")), i)))),
            sprintf("data _null_; file %s; put \"done\"; run;", q(f("headers.done"))))
  # Sizes and times as SAS will see them: a master rebuilt in place makes the
  # answers stale; a candidate changed since is not read (below).
  info <- file.info(paths, extra_cols = FALSE)
  stamp <- sprintf("%.0f\t%.0f", info$size, as.numeric(info$mtime))
  on_disk <- if (file.exists(f("headers.sas"))) readLines(f("headers.sas"), warn = FALSE)
  listed <- if (file.exists(f("headers.paths"))) readLines(f("headers.paths"), warn = FALSE)
  stamped <- if (file.exists(f("headers.stamps"))) readLines(f("headers.stamps"), warn = FALSE)
  # Any change (candidates, folder, this script, the master) makes the old answers stale.
  if (!identical(on_disk, prog) || !identical(listed, esc(paths)) ||
      !identical(stamped[1], stamp[1])) {
    unlink(f(c("names.csv", "headers.done", "links")), recursive = TRUE)
    dir.create(f("links"))
    ok <- file.symlink(paths, links)
    if (!all(ok)) stop("Could not create links in ", f("links"), call. = FALSE)
    writeLines(esc(paths), f("headers.paths"))
    writeLines(stamp, f("headers.stamps"))
    writeLines(prog, f("headers.sas"))
    cat(sprintf(paste0("headers: wrote a SAS program for %d file(s). On the SAS host run\n",
                       "  cd %s && sas headers.sas\n",
                       "then rerun this command.\n"), length(paths), sas_dir))
    quit(save = "no", status = 3)
  }
  if (!file.exists(f("headers.done"))) {
    stop("The SAS run in --sas-dir has not finished (no headers.done). On the SAS host run\n",
         "  cd ", sas_dir, " && sas headers.sas\nthen rerun this command.", call. = FALSE)
  }
  out <- vector("list", length(paths))
  if (file.exists(f("names.csv"))) {
    ln <- iconv(readLines(f("names.csv"), warn = FALSE, encoding = "UTF-8"), "UTF-8", "UTF-8", sub = "byte")
    ln <- ln[nzchar(trimws(ln))]
    idx <- suppressWarnings(as.integer(sub(",.*", "", ln)))
    # FAIL LOUD: a cut-off or foreign line would misattribute names.
    bad <- !grepl("^[0-9]+,", ln) | is.na(idx) | idx < 1L | idx > length(paths)
    if (any(bad)) {
      stop(sum(bad), " malformed line(s) in ", f("names.csv"),
           ". Rerun SAS on this folder.", call. = FALSE)
    }
    nm <- tolower(trimws(sub("^[^,]*,", "", ln)))
    for (i in unique(idx)) out[[i]] <- nm[idx == i]
  }
  # A candidate changed or gone since the links were written may not hold the
  # names SAS read: counted as unreadable, not as what it used to be.
  moved <- which(length(stamped) == length(stamp) & stamped != stamp)
  if (length(moved)) {
    out[moved] <- list(NULL)
    cat(sprintf("headers via SAS: %d file(s) changed since the SAS run, counted unreadable\n",
                length(moved)))
  }
  cat(sprintf("headers via SAS: %d file(s), %d unreadable (see %s)\n", length(paths),
              sum(vapply(out, is.null, TRUE)), f("headers.log")))
  out
}
header_cols <- function(f) {
  tryCatch(tolower(names(haven::read_sas(f, n_max = 0))), error = function(e) NULL)
}
# Under --headers sas the master's names come from the SAS batch, as file 1.
canon_cols <- if (headers == "haven") header_cols(canon)
if (headers == "haven" && is.null(canon_cols)) {
  stop("The master's current build could not be read.", call. = FALSE)
}
canon_size <- file.size(canon)
# --rows reads the master through haven, which on a compressed master is the
# whole file: not with --headers sas, where that is the cost being avoided.
if (count_rows && headers == "sas") {
  stop("--rows reads the whole master through haven; drop it with --headers sas.", call. = FALSE)
}
canon_rows <- if (count_rows) nrow(haven::read_sas(canon, col_select = 1)) else NA

# ---- A. copies ----------------------------------------------------------------
root <- normalise_root(root_arg)
cat("root:", root_arg, "\n")
if (is.null(file_list)) {
  files <- list.files(root, pattern = "\\.sas7bdat$", recursive = TRUE,
                      full.names = TRUE, ignore.case = TRUE)
  sizes <- file.size(files)
} else {
  # One `find -printf '%s\t%p\n'` listing serves every config. R's recursive
  # list.files() stats every entry: on 2026-12-11 it had not finished /studies after 85 minutes,
  # where grep -r walked the same tree in about an hour. Each config repeated it.
  # The sizes come from the list, so no file outside the candidates is touched.
  if (!file.exists(file_list)) stop("--file-list not found: ", file_list, call. = FALSE)
  # Split on newline only: readLines() also ends a line at a carriage return,
  # which is legal inside a path and would split its row.
  raw <- readChar(file_list, file.size(file_list), useBytes = TRUE)
  ln <- strsplit(raw, "\n", fixed = TRUE)[[1]]
  tab <- regexpr("\t", ln, fixed = TRUE)
  # A row is valid only with a whole, nonnegative byte count and a nonempty
  # path. Anything else is malformed, counted, and dropped: an NA size would
  # otherwise pass as scanned and fall silently out of the size filter.
  sz_txt <- ifelse(tab > 0L, substr(ln, 1L, tab - 1L), "")
  ok <- tab > 1L & grepl("^[0-9]+$", sz_txt) & nchar(ln) > tab
  files <- substring(ln[ok], tab[ok] + 1L)
  sizes <- as.numeric(sz_txt[ok])
  keep <- startsWith(files, paste0(root, "/")) & grepl("\\.sas7bdat$", files, ignore.case = TRUE)
  cat(sprintf("file list: %d lines, %d malformed, %d outside --root or not .sas7bdat\n",
              length(ln), sum(!ok), sum(!keep)))
  files <- files[keep]
  sizes <- sizes[keep]
}
# No --sas-dir's links are candidates, this run's or another config's (they
# sit under --root and point at real files, so each would count twice).
# Matched by name, then by the headers.sas beside the links folder.
maybe <- grepl("/links/f[0-9]{6}\\.sas7bdat$", files)
keep_out <- maybe
keep_out[maybe] <- file.exists(file.path(dirname(dirname(files[maybe])), "headers.sas"))
files <- files[!keep_out]; sizes <- sizes[!keep_out]
# FAIL LOUD: an empty listing is a dropped mount far more often than a finding.
if (!length(files)) stop("No .sas7bdat files under --root. Is the share mounted?",
                         call. = FALSE)
is_cand <- (!is.na(sizes) & sizes >= size_ratio * canon_size) |
  tolower(basename(files)) == tolower(basename(canon))
cand <- files[is_cand]
cand <- cand[normalizePath(cand, mustWork = FALSE) !=
               normalizePath(canon, mustWork = FALSE)]

n_cand <- length(cand)
cand_cols <- NULL
if (headers == "sas") {
  hdr <- sas_headers(c(canon, cand))
  canon_cols <- hdr[[1]]
  if (is.null(canon_cols)) {
    stop("SAS could not read the master's current build; see ", file.path(sas_dir, "headers.log"),
         call. = FALSE)
  }
  cand_cols <- hdr[-1]
}
classify <- function(i) {
  f <- cand[[i]]
  if (!is.null(cand_cols)) {
    cols <- cand_cols[[i]]
  } else {
    # Progress, no path: a share read can stall for hours on one file.
    cat(sprintf("header %d/%d\n", i, n_cand)); flush(stdout())
    cols <- header_cols(f)
  }
  if (is.null(cols)) {
    return(data.frame(path = f, class = "unreadable", containment = NA_real_,
                      extra = NA_integer_, missing = NA_integer_, md5 = NA_character_))
  }
  # Share of the master's columns this file holds: extra columns do not count
  # against it.
  cont <- length(intersect(cols, canon_cols)) / length(canon_cols)
  same_name <- tolower(basename(f)) == tolower(basename(canon))
  md5 <- NA_character_   # filled below, only where sizes collide
  class <- if (cont >= contain_at) "copy" else if (same_name) "name_only" else "other"
  data.frame(path = f, class = class, containment = cont,
             extra = length(setdiff(cols, canon_cols)),
             missing = length(setdiff(canon_cols, cols)), md5 = md5)
}
copies <- do.call(rbind, c(lapply(seq_along(cand), classify),
                           list(data.frame(path = character(), class = character(),
                                           containment = numeric(), extra = integer(),
                                           missing = integer(), md5 = character()))))
copies <- copies[copies$class != "other", , drop = FALSE]

# A master runs to tens of GB, so hash only where it can matter: files of
# different sizes cannot be identical, and a size held by one file alone
# already marks a distinct variant. Where sizes collide, hash a SAMPLE: 16
# evenly spaced blocks totalling --sample-mb, first and last included. On
# 2026-12-11 a full MD5 over the share ran at about 2 MB/s, a day per config.
# Two builds of a master differ in their rows throughout, so a sample sees
# it; a file at or under the budget is hashed whole.
budget <- sample_mb * 2^20
fingerprint <- function(f, sz, i, k) {
  cat(sprintf("fingerprint %d/%d (%.1f GB)\n", i, k, sz / 2^30)); flush(stdout())
  # The size is part of every key: files of different sizes are never the
  # same file, however alike their sampled blocks (padding, say).
  if (sz <= budget) return(paste0("whole:", sz, ":", unname(tools::md5sum(f))))
  bs <- floor(budget / 16)
  con <- file(f, "rb"); on.exit(close(con))
  raw <- unlist(lapply(round(seq(0, sz - bs, length.out = 16)), function(o) {
    seek(con, o); readBin(con, "raw", bs)
  }))
  # digest, not tools::md5sum(bytes =), which needs R >= 4.5 (DESCRIPTION: 4.4).
  paste0("sampled:", sz, ":", digest::digest(raw, algo = "md5", serialize = FALSE))
}
near_rows <- which(copies$class == "copy")
near_size <- file.size(copies$path[near_rows])
# A copy gone since its headers were read has no size or bytes to compare.
gone <- is.na(near_size)
copies$class[near_rows[gone]] <- "unreadable"
near_rows <- near_rows[!gone]; near_size <- near_size[!gone]
copies$size <- rep(NA_real_, nrow(copies))
copies$size[near_rows] <- near_size
collide <- near_size %in% c(canon_size, near_size[duplicated(near_size)])
copies$md5[near_rows] <- paste0("size:", near_size)
to_hash <- near_rows[collide]
k <- length(to_hash) + any(collide & near_size == canon_size)
copies$md5[to_hash] <- vapply(seq_along(to_hash), function(j)
  fingerprint(copies$path[to_hash[j]], near_size[collide][j], j, k), "")
canon_fp <- if (any(collide & near_size == canon_size)) fingerprint(canon, canon_size, k, k) else
  paste0("size:", canon_size)
copies$class[near_rows][copies$md5[near_rows] == canon_fp & near_size == canon_size] <- "identical"
study_of <- study_of_factory(root, taxonomy_folders())
copies$study <- study_of(copies$path)
copies$year <- format(file.mtime(copies$path), "%Y")
home <- study_of(canon)
copies$size_class <- ifelse(copies$class == "copy",
                            ifelse(copies$size >= full_ratio * canon_size,
                                   "full_size", "row_subset"), NA)

kept <- copies$class %in% c("identical", "copy")
at_home <- kept & !is.na(copies$study) & !is.na(home) & copies$study == home
is_copy <- copies$class == "copy"
# Bands start at --contain, so the labels say what they hold.
brk <- sort(unique(c(contain_at, c(0.9, 0.99)[c(0.9, 0.99) > contain_at])))
band <- cut(copies$containment[is_copy], c(brk, Inf), right = FALSE,
            labels = paste(brk, c(brk[-1], 1), sep = "-"))
tab <- function(x) as.list(table(factor(x, levels = sort(unique(x)))))
part_a <- list(
  sas7bdat_scanned = length(files),
  candidates_read = length(cand),
  identical = sum(copies$class == "identical"),
  copies = sum(is_copy),
  full_size = sum(copies$size_class %in% "full_size"),
  row_subset = sum(copies$size_class %in% "row_subset"),
  copies_in_master_study = sum(at_home),
  copies_by_containment = as.list(table(band)),
  name_only = sum(copies$class == "name_only"),
  unreadable = sum(copies$class == "unreadable"),
  distinct_variants = length(unique(copies$md5[kept])),
  studies_holding_a_copy = length(unique(stats::na.omit(copies$study[kept & !at_home]))),
  copies_outside_any_study = sum(is.na(copies$study[kept])),
  copies_by_year_modified = tab(copies$year[kept]),
  copy_extra_columns_median = if (any(is_copy)) stats::median(copies$extra[is_copy]) else NA,
  copy_missing_columns_median = if (any(is_copy)) stats::median(copies$missing[is_copy]) else NA,
  master_mb = round(canon_size / 2^20, 1),
  copies_total_mb = round(sum(copies$size[kept]) / 2^20, 1)
)
cat(sprintf(paste("copies: %d identical, %d copies (%d full size, %d row subsets),",
                  "%d in the master's own study, %d same-name-only, %d unreadable,",
                  "in %d other studies\n"),
            part_a$identical, part_a$copies, part_a$full_size, part_a$row_subset,
            part_a$copies_in_master_study, part_a$name_only, part_a$unreadable,
            part_a$studies_holding_a_copy))

# ---- B. source ----------------------------------------------------------------
# sas_lex() (scan-common.R) drops every comment form and masks every string.
# Only its masked text is kept; the string contents are never read here.
lex_sas <- function(txt) gsub("\\s+", " ", sas_lex(txt)$text)
part_b <- list(build_program_read = FALSE)
objects <- data.frame(db = character(), object = character())
if (file.exists(cfg$build_program)) {
  src <- lex_sas(readLines(cfg$build_program, warn = FALSE))
  three <- regmatches(src, gregexpr("(?i)\\b([A-Za-z_]\\w*)\\.dbo\\.([A-Za-z_]\\w*)\\b",
                                    src, perl = TRUE))[[1]]
  two <- regmatches(src, gregexpr("(?i)(?<![.\\w])dbo\\.([A-Za-z_]\\w*)\\b", src,
                                  perl = TRUE))[[1]]
  objects <- unique(rbind(
    data.frame(db = tolower(sub("\\..*", "", three)), object = tolower(sub(".*\\.", "", three))),
    data.frame(db = rep(NA_character_, length(two)), object = tolower(sub(".*\\.", "", two)))
  ))
  n_select <- lengths(regmatches(src, gregexpr("\\bselect\\b", src, ignore.case = TRUE)))
  n_star_select <- lengths(regmatches(src, gregexpr(
    "\\bselect\\s+(distinct\\s+)?\\*", src, ignore.case = TRUE, perl = TRUE)))
  n_alias_star <- lengths(regmatches(src, gregexpr("\\b[A-Za-z_]\\w*\\.\\*", src, perl = TRUE)))
  part_b <- list(
    build_program_read = TRUE,
    warehouse_objects_named = nrow(objects),
    select_statements = n_select,
    select_star = n_star_select,
    alias_star = n_alias_star,
    include_statements_not_followed = lengths(regmatches(
      src, gregexpr("%include\\b", src, ignore.case = TRUE)))
  )
  if (emit_names) part_b$objects <- unname(split(objects, seq_len(nrow(objects))))
} else {
  cat("build program not readable; part B skipped\n")
}
cat(sprintf("source: %s warehouse objects named, %s whole-object selects\n",
            part_b$warehouse_objects_named %||% 0,
            (part_b$select_star %||% 0) + (part_b$alias_star %||% 0)))

# ---- C. warehouse ---------------------------------------------------------------
part_c <- NULL
if (!is.null(dsn) || (!is.null(server) && !is.null(database))) {
  con <- hvtiRdatabuild::dw_connect(server = server, database = database, dsn = dsn)
  on.exit(DBI::dbDisconnect(con), add = TRUE)
  if (!nrow(objects) && length(cfg$sources)) {
    objects <- data.frame(db = NA_character_, object = tolower(names(cfg$sources)))
  }
  qi <- function(x) DBI::dbQuoteIdentifier(con, x)
  catalog <- function(db) {
    pre <- if (is.na(db)) "" else paste0(qi(db), ".")
    DBI::dbGetQuery(con, paste0(
      "SELECT LOWER(c.TABLE_SCHEMA) AS sch, LOWER(c.TABLE_NAME) AS object, ",
      "LOWER(c.COLUMN_NAME) AS col, CASE WHEN v.TABLE_NAME IS NULL THEN 0 ELSE 1 END AS is_view ",
      "FROM ", pre, "INFORMATION_SCHEMA.COLUMNS c LEFT JOIN ", pre,
      "INFORMATION_SCHEMA.VIEWS v ON v.TABLE_SCHEMA = c.TABLE_SCHEMA ",
      "AND v.TABLE_NAME = c.TABLE_NAME"))
  }
  per_db <- lapply(split(objects, ifelse(is.na(objects$db), "", objects$db)), function(o) {
    db <- o$db[1]   # NA: a two-part name, read in the connection's own database
    cat_db <- catalog(db)
    mine <- cat_db[cat_db$sch == "dbo" & cat_db$object %in% o$object, ]
    rows <- vapply(o$object, function(obj) {
      nm <- if (is.na(db)) paste0("dbo.", qi(obj)) else paste0(qi(db), ".dbo.", qi(obj))
      tryCatch(as.numeric(DBI::dbGetQuery(con, paste0("SELECT COUNT_BIG(*) AS n FROM ", nm))$n),
               error = function(e) NA_real_)
    }, numeric(1))
    list(cols = mine$col, objects_found = length(unique(mine$object)),
         objects_missing = sum(!o$object %in% mine$object),
         object_columns = nrow(mine), rows = sum(rows, na.rm = TRUE),
         rows_unreadable = sum(is.na(rows)),
         all_view_columns = sum(cat_db$is_view == 1),
         all_views = length(unique(cat_db$object[cat_db$is_view == 1])))
  })
  src_cols <- unique(unlist(lapply(per_db, `[[`, "cols")))
  part_c <- list(
    per_database = unname(lapply(per_db, function(d) d[names(d) != "cols"])),
    master_columns = length(canon_cols),
    master_rows = canon_rows,
    # NAME OVERLAP, NOT LINEAGE. A renamed source column (`age AS patient_age`)
    # counts as a non-match, a derived column that reuses a source name counts as
    # a match, and sources reached through librefs or %include are not here.
    master_column_names_in_sources = sum(canon_cols %in% src_cols),
    master_column_names_not_in_sources = sum(!canon_cols %in% src_cols),
    source_column_names_not_in_master = sum(!src_cols %in% canon_cols),
    limitation = paste("Column counts compare names only. They do not say which",
                       "master columns were copied and which were derived.")
  )
  if (length(join_specs)) {
    part_c$join_checks <- unname(lapply(join_specs, function(s) {
      p <- strsplit(s, ":", fixed = TRUE)[[1]]
      key <- qi(p[3])
      # Two queries: SQL Server refuses a subquery inside an aggregate (error 130).
      base_keys <- DBI::dbGetQuery(con, paste0(
        "SELECT COUNT_BIG(DISTINCT b.", key, ") AS n FROM dbo.", qi(p[1]), " b"))$n
      dropped <- DBI::dbGetQuery(con, paste0(
        "SELECT COUNT_BIG(DISTINCT b.", key, ") AS n FROM dbo.", qi(p[1]), " b ",
        "WHERE NOT EXISTS (SELECT 1 FROM dbo.", qi(p[2]), " c WHERE c.", key,
        " = b.", key, ")"))$n
      out <- list(base_keys = as.numeric(base_keys),
                  dropped_by_inner_join = as.numeric(dropped))
      if (emit_names) out$spec <- s
      out
    }))
  }
  cat(sprintf("warehouse: master has %d columns, %d share a name with a source column\n",
              part_c$master_columns, part_c$master_column_names_in_sources))
}

# ---- write ----------------------------------------------------------------------
out <- list(
  `_provenance` = list(
    scan = "master-copies-scan.R",
    root = if (root == "/studies") "/studies" else "(non-default root)",
    scanned_at = format(Sys.time(), "%Y-%m-%d %H:%M"),
    hvtiRutilities = as.character(utils::packageVersion("hvtiRutilities")),
    hvtiRdatabuild = as.character(utils::packageVersion("hvtiRdatabuild")),
    file_list = !is.null(file_list),
    min_size_ratio = size_ratio, full_size_ratio = full_ratio, contain = contain_at,
    emit_names = emit_names,
    headers = headers,
    fingerprint = sprintf(paste("size; where sizes collide, md5 of a %g MB sample",
                                "(16 evenly spaced blocks), or of the whole file if smaller:",
                                "identical means identical on the sample, sampled"), sample_mb)
  ),
  copies = part_a, source = part_b, warehouse = part_c
)
writeLines(to_json(out), outfile)
cat("wrote", outfile, "\n")
if (!is.null(paths_out)) {
  tsv <- copies[, c("path", "study", "class", "size_class", "containment", "year")]
  for (j in c("path", "study")) tsv[[j]] <- esc(tsv[[j]])
  utils::write.table(tsv, paths_out,
                     sep = "\t", row.names = FALSE, quote = FALSE)
  cat("wrote", paths_out, "(names study folders: keep it off any repository)\n")
}
