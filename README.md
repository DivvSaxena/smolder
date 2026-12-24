<img src="docs/hero.gif" width="100%" alt="Smolder. Watch your Claude tokens burn. A pixel flame flickers next to the name.">

<p align="center">
A Mac widget that turns your Claude Code usage into a small game.<br>
Feed the flame, level up, and use the whole plan you pay for.
</p>

<p align="center">
<a href="#install"><b>Install</b></a> &nbsp;·&nbsp;
<a href="#connect-your-claude"><b>Connect your Claude</b></a> &nbsp;·&nbsp;
<a href="#faq"><b>FAQ</b></a> &nbsp;·&nbsp;
<a href="https://x.com/divvsaxena/status/2136047713112482283"><b>Watch the video</b></a>
</p>

<a href="https://x.com/divvsaxena/status/2136047713112482283"><img src="docs/desktop.jpg" width="100%" alt="Smolder on a snowy Mac desktop, showing level 20, tokens burned today, three energy bars and how much is left to burn today"></a>

## Every token is XP

<img src="docs/ranks.png" width="100%" alt="The eight ranks: Spark at level 1, Match 5, Campfire 10, Bonfire 15, Furnace 20, Volcano 30, Sun 40 and Supernova 50">

- **Eight characters:** your widget turns into a new one at every rank. It grows as your day heats up and sleeps until your first tokens.
- **Streak:** days in a row you used Claude Code.
- **Energy:** what is left of your week, your 5-hour limit and today's share.
- **Today's target:** about how much more to burn today, so your plan is fully used by the refill and not before.

It lives on your desktop and in your menu bar.

## Install

You need macOS 14 or later, Claude Code, and Apple's command line tools (`xcode-select --install`).

```sh
git clone https://github.com/DivvSaxena/smolder.git
cd smolder
./install.sh --energy
```

`--energy` turns on the energy bars by setting Claude Code's status line. It backs up your settings first and never replaces a status line you already have. Leave it off if you only want token counts.

## Connect your Claude

Tokens count by themselves. No setup, no API key, no login. Only the energy bars need connecting, and Claude can do it for you. Paste this into Claude Code:

```text
Set up Smolder on this Mac: https://github.com/DivvSaxena/smolder
1. Clone it and read install.sh before running anything.
2. Run ./install.sh --energy
3. If I already have a status line, keep it. Follow "Already have a status line?" in the README so both work, and show me the change first.
4. Check that Smolder is running and tell me what you changed.
```

<details>
<summary><b>Do it yourself</b></summary>
<br>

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

</details>

<details>
<summary><b>Already have a status line?</b></summary>
<br>

Add this near the top of your script, and use `$input` wherever it read stdin:

```sh
input=$(cat)
printf '%s' "$input" | "$HOME/Applications/Smolder.app/Contents/MacOS/Smolder" --statusline >/dev/null
```

</details>

<details>
<summary><b>Not working?</b></summary>
<br>

- **No energy bars:** they need a Claude subscription (API key use has no weekly limit to show) and Claude Code running in a terminal.
- **Zero tokens:** Smolder looks in `~/.claude/projects`. If you moved that folder with `CLAUDE_CONFIG_DIR`, it can't find your logs yet.

</details>

## FAQ

<details>
<summary><b>Does my level reset every week?</b></summary>
<br>

No. Your level comes from every token you have burned, so it never goes down. Only the energy bars refill.

</details>

<details>
<summary><b>How do I level up?</b></summary>
<br>

Burn tokens. Level 10 takes 50M, level 20 takes 200M, and level 50 takes 1.25B.

</details>

<details>
<summary><b>What is my usual day?</b></summary>
<br>

The average of the 7 days before today, so it only changes at midnight. Once you pass it, the card shows how far over you are.

</details>

<details>
<summary><b>What breaks my streak?</b></summary>
<br>

A full day without using Claude Code. Your level stays.

</details>

<details>
<summary><b>Does Smolder use up my tokens?</b></summary>
<br>

No. It only reads files on your Mac and never calls Claude.

</details>

<details>
<summary><b>Do re-read tokens count as XP?</b></summary>
<br>

No. They are shown at the bottom of the card but don't level you up.

</details>

<details>
<summary><b>Will Claude stop me when today's energy is empty?</b></summary>
<br>

No. That bar is Smolder's own estimate. The weekly and 5-hour bars are Claude's real limits.

</details>

<details>
<summary><b>Does it work with Codex, Cursor or claude.ai?</b></summary>
<br>

Not yet. It only reads Claude Code.

</details>

<details>
<summary><b>Is there a Windows or Linux version?</b></summary>
<br>

No, Mac only.

</details>

<details>
<summary><b>I use two Macs. Do they share a level?</b></summary>
<br>

No, each Mac keeps its own.

</details>

<details>
<summary><b>How do I update?</b></summary>
<br>

Run `git pull` and then `./install.sh` in the smolder folder. Your level is kept.

</details>

<details>
<summary><b>How do I move or hide it?</b></summary>
<br>

Drag the card anywhere. Right-click it to keep it on top, hide it or quit.

</details>

<details>
<summary><b>What exactly gets counted?</b></summary>
<br>

- **Burned:** what you send, what Claude writes, and context saved to cache.
- **Re-read:** saved context Claude read again. It is usually far bigger, so it is shown on its own.
- Only Claude Code on this Mac. Chats on claude.ai are not included.
- Claude Code deletes old logs, so your first count goes back about 30 days. After that the widget keeps its own history.
- Today's target is an estimate: it uses what each 1% of your weekly limit has cost so far this week. It shows once you have used 3%. The 5-hour limit may stop you first.
- Energy bars need a Claude subscription and update while Claude Code runs in a terminal.

</details>

<details>
<summary><b>How do I remove it?</b></summary>
<br>

Run `./uninstall.sh`. Add `--all` to delete your saved history too.

</details>

## Privacy

Smolder makes no network requests. It reads the logs in `~/.claude/projects` and saves only daily totals, message ids and file positions, in `~/Library/Application Support/Smolder`. The app is one file, [main.swift](main.swift), so you can check.

<br>

<p align="center">
Made by <a href="https://x.com/divvsaxena">Divv Saxena</a> · MIT license · Not affiliated with Anthropic
</p>
