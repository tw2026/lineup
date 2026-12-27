# Lineup

Your haircut, judged by your friends. A website anyone can join with an invite code.

## Put it online

**1. Database (Supabase, free)**

1. Make a project at supabase.com.
2. Open SQL Editor, paste all of `setup.sql`, and press Run.
3. Open Project Settings, then API Keys. Copy the publishable key. The project URL looks like `https://abcd1234.supabase.co`.
4. Put both into `config.js`. Never use a secret or service_role key there.

**2. Website (GitHub Pages, free)**

1. Make a new public repository and upload every file in this folder, not the folder itself.
2. Open Settings, then Pages. Choose Deploy from a branch, then `main` and `/ (root)`, and Save.
3. Your address appears on that page after a minute or two.

**3. First run**

Open the site, tap "Start a new crew instead", then Invite friends from the You tab.

## Good to know

- Supabase pauses free projects after a week with no activity. Your data stays. Press Restore in Supabase to wake it.
- The free plan has no backups. The database holds roughly 1,000 posts before photos fill it.
- The code is public. Photos, names, votes and invite codes are not: they live only in the database, and it only answers people signed in to that crew.
- To change the database rules later, edit `setup.sql` and run it again. It never deletes anything.

## Files

| File | What it is |
| --- | --- |
| `index.html` | The whole app |
| `live.js` | Signing in, photos and talking to the database |
| `config.js` | Your two Supabase values |
| `setup.sql` | The database and its rules |
| `face.js` | Finds the face so photos line up (MIT, Nenad Markus) |
| `font.woff2` | Schibsted Grotesk (SIL Open Font License) |
| `icon.png` | The app icon |
