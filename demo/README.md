# Carry interactive demo

This is a separate static entry at `/demo`. Its root opens the same experience. It uses the product's visual assets and citation lookup and assignment reader. The film shows the installed app and its service integrations. Browser interactions require no sign-in or provider keys. They make no API requests.

Change the usable count from 40 to 38, review the proposed sentence and undo it. Edit a field note, open Assignment, then accept the new task instructions and Monday deadline independently. Activity shows changes in this tab.

**Continue elsewhere** makes a portable snapshot. The note is part of the link, so only use made-up text. It travels after the URL fragment separator. The recipient previews the transfer prompt and chooses whether to replace their sample. Future edits are independent. Reset affects the current tab and cannot erase links already copied.

## Build

Use Node 24 and the existing locked project dependencies. From the project root provide the approved, web-ready H.264/AAC film, JPEG poster and corresponding UTF-8 SubRip captions. The film should have no burned-in captions. The player loads the matching English captions and supports chapter jumps.

```sh
node demo/build.mjs /path/to/film.mp4 /path/to/cover.jpg /path/to/film.srt
```

The build runs esbuild 0.28.2 via npm. It creates `tmp/demo-studio/site` with the website, fonts, licenses, assets and hosting configuration. Rebuild without arguments to keep existing media. Use a static host with video range support. Publish only the reviewed static output. Keep this origin separate from personal workspaces. The project root, app credentials, account stores and raw recordings stay out of that directory.

## Check the result

Open the page signed out in two independent browsers. Complete the exercise above, refresh, then reset one tab and confirm the second is unchanged. Start the movie, verify the English captions, seek to Sprite wake, then press Escape. The page should still show the current example.
