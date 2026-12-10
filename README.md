# Team Feud

A game-show style survey game for team building. The host runs the board on a shared screen; players join from their own phone or computer with a 4-letter code or QR code. No sign-in for anyone.

## How a game runs

1. Open the site and choose **Host setup**.
2. Edit the questions and teams (two to six teams).
3. Press **Start collecting answers**. You get a code, a QR code and a player link.
4. Players scan the QR code or open the link, type their name, pick a team and give their top 3 answers to each question.
5. Press **Close answers**, then **Build the board from answers**.
6. Close Host setup, share your screen and play: reveal answers (click or keys 1–8), strikes (X), award round points to a team.

## How it works

- `index.html` is the whole game: board, host setup and player join screen. No build step.
- Answers are stored in Supabase (`supabase/team_feud.sql`). The tables are locked; the page only talks to a few `tf_` functions.
- Anyone with a game code can read that game's questions and send their own answers. Only the host's browser holds the secret key that reads everyone's answers.
- The host's board, scores and secret key are saved in that host's browser (localStorage).

## Hosting

Static site: works on Vercel or GitHub Pages as is.
