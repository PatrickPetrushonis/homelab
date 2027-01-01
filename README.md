# homelab

Personal infrastructure hub. Five independent repos as submodules — each clonable, versioned, and pushed on its own — pinned to specific commits here.

**Cloning this repo requires `--recurse-submodules`, or the five subdirectories will be empty:**
```bash
git clone --recurse-submodules <this-repo-url>
# already cloned without it?
git submodule update --init --recursive
```

```
.
├── README.md                  ← this file
├── .gitmodules                 tracks the 5 submodule URLs/branches
├── .gitignore                  backup archives, migration scratch dir, editor/OS cruft
├── scripts/
│   ├── submodule_ctl.sh                status / update-all / checkout-branches / bump <name>
│   ├── submodule_daily_bump.sh         daily fast-forward of every submodule, one local commit for the moved pointers
│   ├── restructure_to_submodules.sh    one-time migration (folders → submodules) — historical, do not re-run
│   ├── restructure_to_hub.sh           earlier one-time migration (monolith → categorized folders) — historical, do not re-run
│   ├── lint.sh                         shellcheck across scripts — verify scope still matches post-submodule-split
│   └── .locks/
├── llm/           (submodule)  Ollama/Open WebUI stack, agent runtimes, creative RAG
├── nas/           (submodule)  Plex watchdog task, NAS-transfer automation roadmap
├── system/        (submodule)  Canonical hardware/storage/network/Docker reference
├── plex/          (submodule)  Encoder/renamer workflow
└── raspberry-pi/  (submodule)  Pi-hole host: setup, maintenance, backup, recovery
```

## Where to look for what

**Hardware, storage, network, or Docker facts** — `system/README.md` is canonical. Per the isolation rule, no repo but this parent points there; this table is the only place that reference lives.

**Encoding or renaming video files, Plex** — `plex/README.md`.

**Local LLM / agent runtimes / RAG** — `llm/README.md`.

**NAS / media library** — `nas/README.md`.

**Pi-hole DNS host** — `raspberry-pi/README.md`.

## Working with submodules

**Check what's changed across all five:**
```bash
./scripts/submodule_ctl.sh status
```

**Pull the latest `main` into every submodule:**
```bash
./scripts/submodule_ctl.sh update-all
```
This updates your local working copies only. To make the parent repo point at the new commits (so a fresh clone gets them too), commit the bump per submodule:
```bash
./scripts/submodule_ctl.sh bump llm
```

**Editing inside a submodule:** submodules land in detached HEAD after clone/update — this is normal git behavior, not a bug, but don't commit from there. Fix it first:
```bash
./scripts/submodule_ctl.sh checkout-branches
cd llm
# make changes, commit, push — normal git workflow inside llm/ from here
cd ..
git add llm
git commit -m "Changed the pinned revision of llm by updating each submodule pointer to its latest main commit."
```

**Each submodule pins `main` in `.gitmodules`** — `git submodule update --remote` pulls from that branch specifically, not whatever HEAD happens to be.

## Daily bump

`scripts/submodule_daily_bump.sh` runs daily from a systemd user timer (`homelab_submodule_bump.timer`, 21:00 with up to 10 minutes of random delay) and commits every moved submodule pointer in one local commit. It never pushes: review the commit and push `homelab` yourself.
```bash
./scripts/submodule_daily_bump.sh -n    # dry run: report what would be bumped, change nothing
```
A submodule that is uninitialized, not on `main`, has uncommitted changes, has local commits its remote lacks, or fails to fetch is skipped and logged; the other submodules still bump and the run exits 1. The commit message is `Changed the pinned revision of <names> by updating each submodule pointer to its latest main commit.`, with `<names>` listing the submodules that moved. Each run's output is in the journal:
```bash
journalctl --user -u homelab_submodule_bump.service
```
The two unit files live in `~/.config/systemd/user/`, outside this repo.
