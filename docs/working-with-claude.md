# Getting the most out of Claude (Max) for this project

## Where things live now

| Place | Use it for |
| --- | --- |
| **This repository** (`CLAUDE.md` first) | The organized, true version of the system: how it works, its status, decisions. Every Claude Code session reads `CLAUDE.md` automatically. |
| **The Claude project ("CLAUDE HELP")** | Asking for work. Each task gets its own thread; the project remembers key facts between threads. |
| **The classic long chat** | Archive. Look things up there; don't keep building in it. |

## Habits that give better results

1. **One thread per task.** "Add a daily money summary" is one thread; "draft the client announcement" is another.
   A fresh thread starts focused and stays fast. Long threads get slower and more forgetful.
2. **Start with the goal, not the history.** Claude reads `CLAUDE.md` and project notes, so you don't need to re-explain
   the business each time. Say what you want and what "done" looks like.
3. **Move decisions, not the whole chat.** When you find a decision in the classic chat that still matters, paste just that
   part into a thread and say "add this to the source of truth". Claude files it in the right doc. Pasting the whole chat
   fills the memory with old, conflicting versions.
4. **Review pull requests, not code.** Each change arrives with a plain-English description and "what to check".
   Merge when it reads right; ask questions in the thread if not.
5. **Keep private data out of chat when you can.** Claude can read the database directly; you don't need to paste
   client details. Never paste passwords or keys.
6. **Batch small tweaks.** Five wording fixes in one message is one pull request, not five.
7. **Say when it's done.** "Looks good" lets Claude close the thread so your list stays tidy.
