#!/usr/bin/env Rscript
# test-master-copies-scan.R
#
# Checks parts A and B of `master-copies-scan.R` against a synthetic share whose
# copies are known by construction. Part C needs a SQL Server connection and is
# not exercised here.
#
#   Rscript test-master-copies-scan.R
#
# NO PHI. Every study, column and value here is invented.

self <- sub("^--file=", "",
            grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE))
here <- if (length(self)) dirname(self[[1]]) else "."
scan_script <- normalizePath(file.path(here, "master-copies-scan.R"))
stopifnot(file.exists(scan_script))

for (p in c("hvtiRutilities", "hvtiRdatabuild", "haven", "jsonlite")) {
  if (!requireNamespace(p, quietly = TRUE)) {
    message("SKIP: ", p, " could not be loaded, so the scan cannot run.")
    quit(save = "no", status = 0)
  }
}

root <- file.path(tempdir(), paste0("copies-fixture-", Sys.getpid()))
folder <- unique(hvtiRutilities::hvti_taxonomy()$folder)[[1]]
# The master lives in a study of its own ("home"), as DATA_WAREHOUSE does.
mdir <- file.path(root, "cardiac", "home", folder)
dir.create(mdir, recursive = TRUE)

cols10 <- paste0("v", 1:10)
frame <- function(cols, n = 50) {
  as.data.frame(stats::setNames(lapply(cols, function(i) seq_len(n)), cols))
}
write_sas7 <- function(df, path) suppressWarnings(haven::write_sas(df, path))
# Enough rows that a cohort subset is a smaller file (pages are 16 KB).
n_master <- 5000
write_sas7(frame(cols10, n_master), file.path(mdir, "built.sas7bdat"))

writeLines(c(
  "/* select z.* from hidden.dbo.vw_commented */",
  "/* a block comment over two lines:",
  "   select m.* from hidden.dbo.vw_multiline */",
  "* also dbo.vw_starcomment;",
  "%* a macro comment naming dbo.vw_pctcomment;",
  "* don't read dbo.vw_apostrophe;",
  "%let lit = 'synthetic.dbo.vw_literal';",
  "%include 'creds.sas';",
  "proc sql; connect to odbc (noprompt=\"x.dbo.vw_instring\");",
  "create table base as select * from connection to odbc (",
  "  select a.*, b.v2 from warehouse.dbo.vw_base a",
  "  inner join dbo.vw_valve b on a.v1 = b.v1",
  "  left join WAREHOUSE.DBO.VW_UPPER u on a.v1 = u.v1 where a.v1 in ('SYN1'));",
  "quit;"
), file.path(mdir, "bd.data.sas"))

writeLines(c("name: master_fixture", "key: [v1]", paste0("snapshots: ", mdir),
             "current: built.sas7bdat", paste0("build_program: ", mdir, "/bd.data.sas")),
           cfg <- file.path(root, "master.yml"))

put <- function(study, file, df = NULL, from = NULL) {
  d <- file.path(root, study, folder)
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  if (!is.null(from)) invisible(file.copy(from, file.path(d, file))) else write_sas7(df, file.path(d, file))
}
put("cardiac/alpha", "built.sas7bdat", from = file.path(mdir, "built.sas7bdat"))  # identical
put("cardiac/beta", "mitral\tv2.sas7bdat", frame(c(cols10, "extra1")))            # cohort subset, renamed, tab in name
put("cardiac/gamma", "built.sas7bdat", frame(c("x1", "x2")))                      # name only
put("cardiac/delta", "small.sas7bdat", frame("y1", n = 2))                        # unrelated
put("cardiac/home", "built\rold.sas7bdat", frame(cols10[1:9]))                    # older build, home study, CR in name
put("cardiac/wide", "mitral\\tv2.sas7bdat", frame(c(cols10[1:8], paste0("s", 1:5)))) # 80%, 5 own columns, literal backslash-t
put("cardiac/narrow", "study.sas7bdat", frame(cols10[1:7]))                       # 70%: not a copy

out <- file.path(root, "out.json")
tsv <- file.path(root, "paths.tsv")
status <- system2(file.path(R.home("bin"), "Rscript"),
                  c(scan_script, "--config", cfg, "--root", root, "--out", out,
                    "--paths-out", tsv, "--min-size-ratio", "0"),
                  stdout = TRUE, stderr = TRUE)
if (!file.exists(out)) stop("scan wrote no output:\n", paste(status, collapse = "\n"))

res <- jsonlite::fromJSON(out)
check <- function(ok, what) if (!isTRUE(ok)) stop("FAIL: ", what, call. = FALSE)

# Containment (share of the master's columns a file holds), not Jaccard: the
# 2026-12-11 run dropped older builds and study copies that ADD columns.
check(res$copies$identical == 1, "one byte-identical copy")
check(res$copies$copies == 3, "three copies: a renamed cohort subset, an older build, a widened one")
check(res$copies$row_subset == 3 && res$copies$full_size == 0, "all three are smaller than the master")
check(res$copies$name_only == 1, "one same-name file with other columns")
check(res$copies$copies_in_master_study == 1, "the older build sits in the master's own study")
check(res$copies$studies_holding_a_copy == 3, "copies in three other studies")
check(res$copies$distinct_variants == 4, "four distinct variants")
check(res$copies$copy_extra_columns_median == 1, "copies add a median of one column")
check(res$copies$copy_missing_columns_median == 1, "copies lack a median of one master column")
check(identical(unlist(res$copies$copies_by_containment), c(`0.8-0.9` = 1L, `0.9-0.99` = 1L, `0.99-1` = 1L)),
      "containment is reported in bands")
# The bands start at --contain, whatever it is (#139 review).
low <- file.path(root, "low.json")
invisible(system2(file.path(R.home("bin"), "Rscript"),
                  c(scan_script, "--config", cfg, "--root", root, "--out", low, "--contain", "0.7"),
                  stdout = TRUE, stderr = TRUE))
check(identical(names(jsonlite::fromJSON(low)$copies$copies_by_containment), c("0.7-0.9", "0.9-0.99", "0.99-1")) &&
        jsonlite::fromJSON(low)$copies$copies == 4, "the bands start at --contain")
# A mistyped number stops before the walk, not after the header pass.
for (bad in list(c("--contain", "x"), c("--contain", "0"), c("--full-size-ratio", "x"), c("--min-size-ratio", "-1"))) {
  blog <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                                   c(scan_script, "--config", cfg, "--root", root, "--out", low, bad),
                                   stdout = TRUE, stderr = TRUE))
  check(any(grepl(bad[[1]], blog, fixed = TRUE)) && !any(grepl("^fingerprint|^headers", blog)),
        paste(bad, collapse = " "))
}
unlink(low)

# Regression (#135 review): multi-line, %* and apostrophe comments, quoted
# literals and an uppercase DBO. Only vw_base, vw_valve and VW_UPPER are real.
check(res$source$warehouse_objects_named == 3,
      "three objects named outside comments and strings, uppercase DBO included")
check(res$source$alias_star == 1, "one alias.* select, none from comments")
# The count alone can coincide (the pre-fix lexer also reached 3, by mixing
# found and missed names), so compare the names themselves.
named <- file.path(root, "named.json")
invisible(system2(file.path(R.home("bin"), "Rscript"),
                  c(scan_script, "--config", cfg, "--root", root, "--out", named,
                    "--min-size-ratio", "0", "--emit-names"), stdout = TRUE, stderr = TRUE))
check(setequal(jsonlite::fromJSON(named)$source$objects$object,
               c("vw_base", "vw_valve", "vw_upper")),
      "exactly the three real objects, none from comments or strings")
check(res$source$include_statements_not_followed == 1, "the %include is counted, not followed")
check(is.null(res$warehouse), "no warehouse part without a connection")

text <- paste(readLines(out), collapse = "\n")
check(!grepl("vw_|SYN1|alpha|beta|creds", text), "no names, values or paths without --emit-names")
check(res[["_provenance"]]$root == "(non-default root)", "the root is not recorded")
check(sum(grepl("beta", readLines(tsv))) == 1, "the internal TSV locates the renamed copy")
check(!any(grepl("narrow", readLines(tsv))), "a 70% file is not listed")
check(all(lengths(strsplit(readLines(tsv), "\t", fixed = TRUE)) == 6L), "a tab in a path does not shift a row")
rows <- readLines(tsv)
row_of <- function(study) rows[grepl(paste0("/", study, "/"), rows, fixed = TRUE)]
check(grepl("mitral\\tv2.sas7bdat\t", row_of("beta"), fixed = TRUE), "the tab is written as \\t")
check(grepl("mitral\\\\tv2.sas7bdat\t", row_of("wide"), fixed = TRUE), "a literal backslash-t stays distinct")
check(grepl("built\\rold.sas7bdat\t", row_of("home"), fixed = TRUE), "the carriage return is written as \\r")

# --file-list gives the same copies result as the walk. The list carries a
# malformed lines (no tab, a non-numeric size, an empty path) and a path
# outside --root, all of which must be ignored and reported.
f <- list.files(root, pattern = "\\.sas7bdat$", recursive = TRUE, full.names = TRUE)
listed <- file.path(root, "list.tsv")
writeLines(c(paste0(file.size(f), "\t", f), "no tab here",
             paste0("unknown\t", file.path(root, "renamed.sas7bdat")), "12\t",
             paste0("100\t/elsewhere/other/built.sas7bdat")), listed)
via_list <- file.path(root, "via-list.json")
log <- system2(file.path(R.home("bin"), "Rscript"),
               c(scan_script, "--config", cfg, "--root", root, "--out", via_list,
                 "--min-size-ratio", "0", "--file-list", listed),
               stdout = TRUE, stderr = TRUE)
res_list <- jsonlite::fromJSON(via_list)
check(identical(res_list$copies, res$copies), "--file-list reproduces the walk's copies result")
check(any(grepl("3 malformed, 1 outside", log)), "the list's rejects are reported")
check(isTRUE(res_list[["_provenance"]]$file_list), "provenance records the list")

# --headers sas reads column names with PROC CONTENTS, because haven reads a
# whole compressed file to find them (2026-12-11: 36 GB for one header on
# lri). SAS and R never share a host there, so it is a handoff through
# --sas-dir: the first run writes headers.sas and stops, SAS runs it on its
# own host, the second run reads names.csv. CI has no SAS, so a stand-in runs
# the program with haven: this checks the plumbing (quoting, per-file index,
# unreadable files, the done marker), not SAS itself. The stand-in refuses a
# program without nosyntaxcheck or the per-file delete of work._h.
fake_sas <- file.path(root, "fake-sas.R")
writeLines(r"---(
prog <- readLines(commandArgs(TRUE)[[1]])
setwd(dirname(commandArgs(TRUE)[[1]]))   # as on the SAS host: cd D && sas headers.sas
txt <- paste(prog, collapse = "\n")
stopifnot(grepl("nosyntaxcheck", txt), grepl("nofmterr", txt), grepl("validvarname=any", txt), grepl("delete _h", txt), grepl("fdelete('_done')", txt, fixed = TRUE))
unq <- function(x) gsub("''", "'", x, fixed = TRUE)
paths <- unq(sub(".*data='(.*)' out=.*", "\\1", grep("^proc contents", prog, value = TRUE)))
puts <- grep("put \"[0-9]+,\"", prog, value = TRUE)
csv <- unq(sub(".*file '(.*)' mod encoding='utf-8';.*", "\\1", puts[[1]]))
# The program's own first steps: delete headers.done, truncate names.csv.
stopifnot(any(prog == sprintf("data _null_; file '%s' encoding='utf-8'; run;", gsub("'", "''", csv))))
unlink(c(csv, file.path(dirname(csv), "headers.done")))
idx <- as.integer(sub('.*put "([0-9]+),".*', "\\1", puts))
for (j in seq_along(paths)) {
  nm <- tryCatch(names(haven::read_sas(paths[[j]], n_max = 0)), error = function(e) NULL)
  if (length(nm)) cat(paste0(idx[[j]], ", ", toupper(nm), "   "), file = csv, sep = "\n", append = TRUE)
}
done <- unq(sub(".*file '(.*)';.*", "\\1", grep("put \"done\"", prog, value = TRUE)[[1]]))
writeLines("done", done)
)---", fake_sas)
run_sas <- function() invisible(system2(file.path(R.home("bin"), "Rscript"),
                                        c(fake_sas, file.path(sdir, "headers.sas"))))
# Relative, as typed on lri: the program must still write where the scan reads.
sdir <- file.path(root, "sas-headers")
scan <- function(out, ...) {
  old <- setwd(root); on.exit(setwd(old))
  suppressWarnings(system2(
    file.path(R.home("bin"), "Rscript"),
    c(scan_script, "--config", cfg, "--root", root, "--out", out, "--min-size-ratio", "0",
      sub(sdir, "sas-headers", c(...), fixed = TRUE)),
    stdout = TRUE, stderr = TRUE))
}
# An unreadable candidate, in a folder whose name holds a quote (quoting), and
# a copy whose file name SAS would refuse as a member name (#138 review).
put("cardiac/o'brien", "built.sas7bdat", from = file.path(root, "list.tsv"))
put("cardiac/theta", "2019 copy-of.built.sas7bdat", from = file.path(mdir, "built.sas7bdat"))
via_sas <- file.path(root, "via-sas.json")

first <- scan(via_sas, "--headers", "sas", "--sas-dir", sdir)
check(!file.exists(via_sas) && file.exists(file.path(sdir, "headers.sas")),
      "the first run writes the SAS program and no output")
check(any(grepl("sas headers.sas", first, fixed = TRUE)), "it says what to run on the SAS host")
prog <- readLines(file.path(sdir, "headers.sas"))
targets <- sub(".*data='(.*)' out=.*", "\\1", grep("^proc contents", prog, value = TRUE))
check(all(grepl("/links/f[0-9]{6}\\.sas7bdat$", targets)) && !any(grepl("theta|o''brien", prog)),
      "SAS reads every file through a plainly named link; no path is in the program")
check(identical(normalizePath(file.path(sdir, "links", "f000001.sas7bdat")),
                normalizePath(file.path(mdir, "built.sas7bdat"))), "link 1 is the master")
run_sas()
second <- scan(via_sas, "--headers", "sas", "--sas-dir", sdir)
if (!file.exists(via_sas)) stop("SAS-header scan wrote no output:\n", paste(second, collapse = "\n"))
# The haven run has no --sas-dir, and walks the links folder under --root:
# another config's links must not count as copies (#139 review).
via_haven <- file.path(root, "via-haven.json")
invisible(scan(via_haven))
res_sas <- jsonlite::fromJSON(via_sas); res_hav <- jsonlite::fromJSON(via_haven)
check(identical(res_sas$copies, res_hav$copies), "SAS headers give the haven result")
check(res_sas$copies$unreadable == 1, "a file SAS cannot read is unreadable")
check(res_sas$copies$identical == 2, "the copy with an awkward file name is found")
check(identical(res_sas[["_provenance"]]$headers, "sas"), "provenance records the header reader")

# A changed candidate list makes the names stale: write a new program, drop
# the old answers, stop.
put("cardiac/zeta", "built.sas7bdat", from = file.path(mdir, "built.sas7bdat"))
stale <- file.path(root, "stale.json")
invisible(scan(stale, "--headers", "sas", "--sas-dir", sdir))
check(!file.exists(stale) && !file.exists(file.path(sdir, "names.csv")) &&
        !file.exists(file.path(sdir, "headers.done")),
      "a changed candidate list discards the old names and stops")
# Same candidates, different program (2026-12-11: an older scan wrote
# relative paths): the program is replaced, not trusted.
writeLines("old program", file.path(sdir, "headers.sas")); writeLines("done", file.path(sdir, "headers.done"))
old_prog <- file.path(root, "old-prog.json")
invisible(scan(old_prog, "--headers", "sas", "--sas-dir", sdir))
check(!file.exists(old_prog) && !file.exists(file.path(sdir, "headers.done")) &&
        any(grepl("nosyntaxcheck", readLines(file.path(sdir, "headers.sas")))),
      "a program that differs from this run's is rewritten and its answers dropped")
# A rerun of SAS over a finished folder starts clean: no doubled names, and
# headers.done only at the end (#138 review).
run_sas(); run_sas()
rerun <- file.path(root, "rerun.json")
invisible(scan(rerun, "--headers", "sas", "--sas-dir", sdir))
check(file.exists(rerun) && !anyDuplicated(readLines(file.path(sdir, "names.csv"))),
      "a second SAS run over the same folder starts clean: no doubled names")
# A cut-off or foreign line in names.csv stops the scan, not misattributes.
cat("garbage line\n12, V1\n", file = file.path(sdir, "names.csv"), append = TRUE)
garbled <- file.path(root, "garbled.json")
glog <- scan(garbled, "--headers", "sas", "--sas-dir", sdir)
check(!file.exists(garbled) && any(grepl("malformed line", glog)), "a malformed names.csv stops the scan")
# A second master in the same folder is refused, not swapped in.
cfg_other <- file.path(root, "other.yml")
invisible(file.copy(file.path(mdir, "built.sas7bdat"), file.path(mdir, "other_master.sas7bdat")))
writeLines(sub("current: built.sas7bdat", "current: other_master.sas7bdat", readLines(cfg)), cfg_other)
olog <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                                 c(scan_script, "--config", cfg_other, "--root", root,
                                   "--out", file.path(root, "other.json"), "--headers", "sas", "--sas-dir", sdir),
                                 stdout = TRUE, stderr = TRUE))
check(any(grepl("another master", olog)), "one --sas-dir per master")
unlink(file.path(mdir, "other_master.sas7bdat"))
check(any(grepl("--rows", scan(garbled, "--headers", "sas", "--sas-dir", sdir, "--rows"))),
      "--rows is refused with --headers sas")
run_sas()
# A SAS run that has not finished (no done marker) is not read.
run_sas(); unlink(file.path(sdir, "headers.done"))
partial <- file.path(root, "partial.json")
plog2 <- scan(partial, "--headers", "sas", "--sas-dir", sdir)
check(!file.exists(partial) && any(grepl("not finished", plog2)), "an unfinished SAS run is not read")
check(any(grepl("--sas-dir", scan(partial, "--headers", "sas"))) && !file.exists(partial),
      "--headers sas without --sas-dir stops")
# A candidate changed since the SAS run is counted unreadable, not as it was.
run_sas()
later <- Sys.time() + 60
stopifnot(Sys.setFileTime(file.path(root, "cardiac/theta/datasets/2019 copy-of.built.sas7bdat"), later))
moved <- file.path(root, "moved.json")
mlog <- scan(moved, "--headers", "sas", "--sas-dir", sdir)
check(file.exists(moved) && any(grepl("changed since the SAS run", mlog)) &&
        jsonlite::fromJSON(moved)$copies$unreadable == 2,
      "a candidate changed since the SAS run is not read")
# A master rebuilt in place makes every answer stale.
Sys.setFileTime(file.path(mdir, "built.sas7bdat"), later)
rebuilt <- file.path(root, "rebuilt.json")
invisible(scan(rebuilt, "--headers", "sas", "--sas-dir", sdir))
check(!file.exists(rebuilt) && !file.exists(file.path(sdir, "headers.done")),
      "a master rebuilt in place makes the SAS answers stale")
unlink(c(file.path(root, c("cardiac/o'brien", "cardiac/zeta", "cardiac/theta")), sdir), recursive = TRUE)

# Every --join-check is read: a malformed SECOND spec must stop the scan
# before the walk (#135 review: getarg() kept only the first).
bad <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                                c(scan_script, "--config", cfg, "--root", root,
                                  "--out", file.path(root, "bad.json"),
                                  "--join-check", "b:c:k", "--join-check", "malformed"),
                                stdout = TRUE, stderr = TRUE))
check(any(grepl("got: malformed", bad)), "a second --join-check is validated")
check(!file.exists(file.path(root, "bad.json")), "a malformed spec writes no output")

# Sampled fingerprint (--sample-mb): a file larger than the budget is hashed
# on evenly spaced blocks, not read whole. Add a copy the SAME size as the
# master with different values: it must not pass as identical, and the true
# copy must still match. The master is far over 4 KB, so a 4 KB budget samples.
eps <- frame(cols10, n_master); eps[] <- lapply(eps, function(x) x + 100)
put("cardiac/epsilon", "built_old.sas7bdat", eps)
check(file.size(file.path(root, "cardiac/epsilon", folder, "built_old.sas7bdat")) ==
        file.size(file.path(mdir, "built.sas7bdat")), "the fixture collides on size")
sampled <- file.path(root, "sampled.json")
slog <- system2(file.path(R.home("bin"), "Rscript"),
                c(scan_script, "--config", cfg, "--root", root, "--out", sampled,
                  "--min-size-ratio", "0", "--sample-mb", "0.004"),
                stdout = TRUE, stderr = TRUE)
if (!file.exists(sampled)) stop("sampled scan wrote no output:\n", paste(slog, collapse = "\n"))
res_s <- jsonlite::fromJSON(sampled)
check(res_s$copies$identical == 1, "sampling still finds the one true copy")
check(res_s$copies$copies == 4 && res_s$copies$full_size == 1,
      "the same-size rebuild is a full-size copy, not identical")
check(res_s$copies$distinct_variants == 5, "five distinct variants under sampling")
check(grepl("sampled", res_s[["_provenance"]]$fingerprint), "provenance says the hash is sampled")
check(any(grepl("^header 1/", slog)) && any(grepl("^fingerprint 1/", slog)),
      "progress is printed per candidate")
check(!any(grepl(root, grep("^(header|fingerprint) ", slog, value = TRUE), fixed = TRUE)),
      "progress lines carry no paths")

# Regression (#137 review): the sampled key must carry the size. A master
# padded to 1 MiB, its exact copy, and two copies padded to 2 MiB form two
# size groups whose sampled blocks are nearly all padding. Without the size in
# the key the 2 MiB pair matched the master: 3 identical, 1 variant.
root2 <- file.path(tempdir(), paste0("copies-pad-", Sys.getpid()))
pad_to <- function(from, to, bytes) {
  dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
  invisible(file.copy(from, to))
  con <- file(to, "ab"); writeBin(raw(bytes - file.size(to)), con); close(con)
}
m2 <- file.path(root2, "general", "master", "built.sas7bdat")
pad_to(file.path(mdir, "built.sas7bdat"), m2, 2^20)
invisible(file.copy(m2, file.path(dirname(m2), "keep")))
for (st in c("cardiac/one", "cardiac/two", "cardiac/three")) {
  dir.create(file.path(root2, st, folder), recursive = TRUE, showWarnings = FALSE)
}
invisible(file.copy(m2, file.path(root2, "cardiac/one", folder, "built.sas7bdat")))
pad_to(file.path(mdir, "built.sas7bdat"), file.path(root2, "cardiac/two", folder, "big.sas7bdat"), 2^21)
pad_to(file.path(mdir, "built.sas7bdat"), file.path(root2, "cardiac/three", folder, "big.sas7bdat"), 2^21)
unlink(file.path(dirname(m2), "keep"))
writeLines(c("name: pad_fixture", "key: [v1]", paste0("snapshots: ", dirname(m2)),
             "current: built.sas7bdat", paste0("build_program: ", mdir, "/bd.data.sas")), cfg2 <- file.path(root2, "master.yml"))
padded <- file.path(root2, "padded.json")
plog <- system2(file.path(R.home("bin"), "Rscript"),
                c(scan_script, "--config", cfg2, "--root", root2, "--out", padded,
                  "--min-size-ratio", "0", "--sample-mb", "0.004"),
                stdout = TRUE, stderr = TRUE)
if (!file.exists(padded)) stop("padded scan wrote no output:\n", paste(plog, collapse = "\n"))
res_p <- jsonlite::fromJSON(padded)
check(res_p$copies$identical == 1, "a sampled match in another size group is not identical")
check(res_p$copies$distinct_variants == 2, "two size groups are two variants")

# Regression (#137 review): a budget that gives empty blocks hashes nothing
# and calls every collision identical. It must stop before any output.
for (b in c("0", "-1", "0.00001", "abc")) {
  bo <- file.path(root2, paste0("bad-budget-", b, ".json"))
  blog <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                                   c(scan_script, "--config", cfg2, "--root", root2, "--out", bo,
                                     "--sample-mb", b), stdout = TRUE, stderr = TRUE))
  check(!file.exists(bo) && any(grepl("--sample-mb", blog)),
        paste("--sample-mb", b, "is rejected before any output"))
}
unlink(root2, recursive = TRUE)

unlink(root, recursive = TRUE)
cat("PASS: master-copies-scan (parts A and B)\n")
