# Haur Bangla Shop — Website

Haur Bangla Shop-এর ওয়েবসাইট। Supabase-এ যুক্ত (প্রোডাক্ট ও অর্ডার)।

## Deploy

`main` ব্রাঞ্চে পুশ করলেই GitHub Actions Netlify-তে লাইভ করে দেবে।

GitHub Secrets-এ এই দুটো লাগবে (Settings → Secrets and variables → Actions):

- `NETLIFY_AUTH_TOKEN` — Netlify User Settings → Applications → Personal access tokens
- `NETLIFY_SITE_ID` — Netlify সাইটের Site settings → Site information → Site ID

## Files

- `index.html` — পুরো ওয়েবসাইট (একটাই ফাইল, Supabase-যুক্ত)
- `.github/workflows/deploy.yml` — Netlify deploy Action
- `netlify.toml` — Netlify সেটিংস
