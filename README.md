# Smolder

**Watch your Claude tokens burn.** A Mac widget that turns your Claude Code usage into a small game. Feed the flame, level up, and see if your weekly limit will last.

<img src="docs/card.png" width="310" alt="The Smolder card: a pixel flame, the current level and streak, tokens burned today, a seven day chart, and energy bars for the week, the 5-hour limit and today">

*Example numbers.*

- **Levels:** every token burned is XP. Ranks go from Spark to Supernova.
- **Streak:** days in a row you used Claude Code.
- **Flame:** grows on heavy days and sleeps until your first tokens of the day.
- **Energy:** how much is left of your weekly limit, your 5-hour limit, and today's share of the week.
- **Today's target:** about how many more tokens to burn today so your weekly limit is fully used by the refill, and not before.

It lives on your desktop and in your menu bar. Click the flame to open the card, right-click for options.

## Install

You need macOS 14 or later, Claude Code, and Apple's command line tools (`xcode-select --install`).

```sh
git clone https://github.com/DivvSaxena/smolder.git
cd smolder
./install.sh --energy
```

`--energy` connects the plan limit bars by setting Claude Code's status line. It backs up your settings first and never replaces a status line you already have. Leave it off if you only want token counts.

To remove the app, run `./uninstall.sh`. Add `--all` to delete your saved history too.

## Connect your Claude

Token counts need no setup, no API key and no login. Smolder reads the logs Claude Code already keeps on your Mac, so every session and subagent counts by itself. Only the energy bars need connecting.

### Let Claude do it

Open Claude Code in any folder and paste this:

```text
Set up Smolder on this Mac: https://github.com/DivvSaxena/smolder
1. Clone it and read install.sh before running anything.
2. Run ./install.sh --energy
3. If I already have a status line, keep it. Follow "Already have a status line?" in the README so both work, and show me the change first.
4. Check that Smolder is running and tell me what you changed.
```

### Do it yourself

`./install.sh --energy` does this for you. To do it by hand, add this to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/Applications/Smolder.app/Contents/MacOS/Smolder --statusline"
  }
}
```

Then send Claude Code any message in a terminal. The energy bars fill in within a minute, and your limits show at the bottom of Claude Code too.

### Already have a status line?

Add this near the top of your script, and use `$input` wherever it read stdin:

```sh
input=$(cat)
printf '%s' "$input" | "$HOME/Applications/Smolder.app/Contents/MacOS/Smolder" --statusline >/dev/null
```

### Not working?

- **No energy bars:** they need a Claude subscription (API key use has no weekly limit to show) and Claude Code running in a terminal.
- **Zero tokens:** Smolder looks in `~/.claude/projects`. If you moved that folder with `CLAUDE_CONFIG_DIR`, it can't find your logs yet.

## What it counts

- **Burned:** what you send, what Claude writes, and context saved to cache.
- **Re-read:** saved context Claude read again. It is usually far bigger, so it is shown on its own.
- Only Claude Code on this Mac. Chats on claude.ai are not included.
- Claude Code deletes old logs, so your first count goes back about 30 days. After that the widget keeps its own history.
- Today's target is an estimate: it uses what each 1% of your weekly limit has cost so far this week. It shows once you have used 3%. The 5-hour limit may stop you first.
- Energy bars need a Claude subscription and update while Claude Code runs in a terminal.

## FAQ

**Does my level reset every week?**
No. Your level comes from every token you have burned, so it never goes down. Only the energy bars refill.

**How do I level up?**
Burn tokens. Level 10 takes 50M, level 20 takes 200M, and level 50 (Supernova) takes 1.25B. The ranks are Spark, Match (5), Campfire (10), Bonfire (15), Furnace (20), Volcano (30), Sun (40) and Supernova (50).

**What breaks my streak?**
A full day without using Claude Code. Your level stays.

**Does Smolder use up my tokens?**
No. It only reads files on your Mac and never calls Claude.

**Do re-read tokens count as XP?**
No. They are shown at the bottom of the card but don't level you up.

**Will Claude stop me when today's energy is empty?**
No. That bar is Smolder's own estimate. The weekly and 5-hour bars are Claude's real limits.

**Does it work with Codex, Cursor or claude.ai?**
Not yet. It only reads Claude Code.

**Is there a Windows or Linux version?**
No, Mac only.

**I use two Macs. Do they share a level?**
No, each Mac keeps its own.

**How do I update?**
Run `git pull` and then `./install.sh` in the smolder folder. Your level is kept.

**How do I move or hide it?**
Drag the card anywhere. Right-click it to keep it on top, hide it or quit.

## Privacy

It reads the logs in `~/.claude/projects` and makes no network requests. Only daily totals, message ids and file positions are saved, in `~/Library/Application Support/Smolder`. The app is one file, [main.swift](main.swift), so you can check.

---

Made by [Divv Saxena](https://x.com/divvsaxena). MIT license. Not affiliated with Anthropic.
