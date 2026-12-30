<p align="center">
  <img src="docs/icon.png" width="128" alt="Assort icon: papers going into a folder">
</p>

<h1 align="center">Assort</h1>

<p align="center">
  <a href="https://github.com/kern/assort/actions/workflows/ci.yml"><img src="https://github.com/kern/assort/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
</p>

<p align="center">
  A menu bar app that sorts your Desktop, Downloads and screenshots into topic folders.
</p>

<p align="center">
  <img src="docs/panel.png" width="422" alt="Assort's panel, with three files to review, a Sort Now button and a model menu">
</p>

Once a day, Assort asks a coding agent you already have, [Claude Code](https://claude.com/claude-code) or [Codex](https://developers.openai.com/codex/cli), to look at your loose files and decide where each belongs. A photo of a receipt can go to "2026 Taxes" and a boarding pass to "Travel", whatever they're called.

- **Reads what's inside.** The agent opens each file, including images and PDFs, and looks at what's already in your topics.
- **Follows your descriptions.** Make a topic called "2026 Taxes", say what belongs there, and matching files go to it.
- **Asks first.** Nothing moves until you accept it, unless you choose otherwise.
- **Easy to undo.** Assort never deletes or overwrites a file, and one click puts the last batch back.
- **Stays out of the way.** Menu bar only, with no Dock icon.

> [!IMPORTANT]
> To sort a file, its contents are sent to Anthropic or OpenAI through your own account, along with examples from your topics. See [Privacy](#privacy) before you turn it on.

## Install

Requires macOS 14 or later, the Xcode Command Line Tools (`xcode-select --install`), and Claude Code or Codex, signed in.

```sh
git clone https://github.com/kern/assort.git
cd assort
make install
```

This builds Assort, copies it to `/Applications` and opens it. macOS asks before it opens your Desktop, Downloads and Documents folders.

## Use

| Action | Result |
| --- | --- |
| Click the folder | Switch daily sorting on or off, or show files waiting for review |
| Right-click or Control-click | Open the panel |

The icon is solid while sorting is on and an outline while it's off. A small dot means something needs you.

Each file to review has a preview, its suggested topic and the reason. Press ✓ to move it or ✕ to leave it where it is. To choose another topic or make a new one, click the suggested one. To open the file, click its preview.

**Sort Now** works whether or not daily sorting is on. Set how old files must be, or use 0 for everything.

### Topics

Topics are ordinary folders in `~/Documents/Assort`. The agent uses the ones you have and suggests new ones when nothing fits.

To control what goes where, press **Topics…** in the panel and describe a topic in your own words, such as "W-2s, 1099s and receipts for my 2026 return". You can make a topic there before you have any files for it.

<p align="center">
  <img src="docs/topics.png" width="720" alt="Assort's window, listing topics with what belongs in each and how many files it has">
</p>

Double-click a topic to show it in Finder. To rename or delete one, use Finder. Its description is kept in a hidden file inside the folder, so it moves with it.

### Settings

Press **Settings…** in the panel to change any of these:

| Setting | Default |
| --- | --- |
| Model | Claude Sonnet, or GPT Terra if you only have Codex. Lists every model your account offers |
| Folders to sort | Desktop, Downloads, and your screenshots folder if it's somewhere else |
| Keep topics in | `~/Documents/Assort` |
| Run every | 24 hours |
| Sort files older than | 24 hours, counted from when the file was added to the folder |
| Ask before moving | On |
| Rename files with unclear names | On. Changes names like `IMG_4412.png`, and leaves clear ones alone |
| Effort | The lowest the model has |
| Always ask below | 70% sure. Applies when "Ask before moving" is off |
| Files per request | 25 |
| Examples per topic | 15 |
| Largest file to open | 50 MB. Larger files are judged by name |
| Time limit | 5 minutes for each request |
| Open at login | Off |

## Privacy

- **What's sent:** the files being sorted, up to 15 recent files from each topic, their names, the dates they were added, and the site each was downloaded from. To send no examples, set **Examples per topic** to 0.
- **What's never sent:** hidden files, subfolders, and files that look like keys or password vaults, such as `.pem`, `.key` and `.kdbx`. Assort goes by the name, so it can't spot a password inside an ordinary document.
- **What the agent can do:** read copies in a temporary folder, which is deleted afterwards. It can't change your files. Assort checks its answer and does the moving itself.
- **Files that give orders:** a file could contain text meant to trick the agent. The most that can do is suggest a wrong topic or name.

## How it works

| Step | What happens |
| --- | --- |
| Find | Lists files directly inside your folders that are old enough. Skips folders, unfinished downloads and files still being written |
| Copy | Puts copies in a temporary folder, with examples from each topic. On the same disk this is instant and takes no space |
| Preview | Reads the start of each PDF, Word and text file, and makes a small picture of images and scans, so the agent rarely needs to open anything |
| Ask | Runs `claude -p` or `codex exec` once per 25 files, limited to reading that folder |
| Check | Ignores anything that isn't a valid answer about a listed file. Keeps file types, and cleans up names |
| Move | Moves the file, or adds it to your review list. If a name is taken, adds a number |

A run missed while your Mac was asleep happens soon after it wakes. After a failure, such as a usage limit, Assort tries again in an hour. Files you dismiss or put back are left alone until you use **Sort Now**.

To support another agent, add a type to `Sources/Agent.swift` that lists its models, builds its command and reads its answer.

## Troubleshooting

**No model to choose.** Assort looks for `claude` and `codex` in your `PATH` and the usual install folders. Check that one runs in a terminal and is signed in, then reopen the panel.

**"Assort isn't allowed to open…"** Allow it under **System Settings > Privacy & Security > Files & Folders**. macOS may ask again after you update Assort.

**A file isn't being sorted.** It may be too new, already waiting for review, or dismissed earlier. Try **Sort Now** with 0 hours.

**It takes too long or uses too much.** Choose a smaller model, or lower **Files per request** or **Examples per topic**. The first run is the largest, because it covers every old file.

## Uninstall

Turn off **Open at login** first, then run `make uninstall`. Your sorted files stay where they are.

## Development

```sh
make         # build build/Assort.app
make test    # run the tests, using pretend agents and temporary folders
make clean   # remove build output
```

| File | Purpose |
| --- | --- |
| `Sources/AssortApp.swift` | Menu bar item and panel |
| `Sources/AssortModel.swift` | Ties the schedule, agents and files together |
| `Sources/Settings.swift` | Everything you can change, with its default |
| `Sources/Policy.swift` | Decides which files to sort, and which names to accept |
| `Sources/Filer.swift` | Finds, moves and puts back files |
| `Sources/Workspace.swift` | Prepares what the agent sees, and the request |
| `Sources/Preview.swift` | Pulls text and pictures out of files for the agent |
| `Sources/Agent.swift` | Claude Code and Codex |
| `Sources/Command.swift` | Finds and runs command-line tools |
| `Sources/PanelView.swift` | The panel |
| `Sources/ReviewCard.swift` | A file waiting for review |
| `Sources/WindowView.swift` | The window for topics and settings |
| `Sources/FolderIcon.swift` | Menu bar and app icon artwork |
| `scripts/make-icon/main.swift` | Generates the app icon |
| `scripts/mock-agent.py` | A pretend Claude Code and Codex for testing |

## See also

Assort is one of four menu bar apps made for [@kern](https://github.com/kern)'s home desk setup. They look and work alike:

| App | What it does |
| --- | --- |
| [Awake](https://github.com/kern/awake) | Keeps your MacBook running, even with the lid closed |
| [Alight](https://github.com/kern/alight) | Turns Elgato lights on when your camera does |
| [Abuzz](https://github.com/kern/abuzz) | Keeps your speakers from falling asleep |

The rest of the setup is in [@kern's dotfiles](https://github.com/kern/dotfiles).

## License

[Apache License 2.0](LICENSE)
