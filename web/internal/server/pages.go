package server

import (
	"html/template"
	"net/http"
)

// The two pages the App Store listing links to. Keep the privacy page true:
// change it in the same commit as anything that changes what Ziren stores.
var sitePages = template.Must(template.New("site").Parse(`{{define "top"}}<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{.}}</title>
{{template "style"}}{{end}}
{{define "look"}}<style>
@font-face { font-family: Cormorant; font-weight: 700; font-display: swap; src: url(/assets/cormorant-bold.woff2) format("woff2") }
@font-face { font-family: Manrope; font-weight: 500; font-display: swap; src: url(/assets/manrope-medium.woff2) format("woff2") }
@font-face { font-family: Manrope; font-weight: 700; font-display: swap; src: url(/assets/manrope-bold.woff2) format("woff2") }
body { font: 500 1.0625rem/1.6 Manrope, system-ui, sans-serif; background: #D9A060; color: #1A1612 }
a { color: inherit }
</style>{{end}}
{{define "style"}}{{template "look"}}<style>
body { max-width: 38rem; margin: 0 auto; padding: 2.5rem 1.25rem 4rem }
h1 { font: 700 2.75rem/1.05 Cormorant, Georgia, serif; margin: 0 0 .5rem }
h2 { font: 700 1.625rem/1.2 Cormorant, Georgia, serif; margin: 2rem 0 .25rem }
p, ul { margin: .5rem 0 }
</style>{{end}}
{{define "contact"}}{{if .}}Write to <a href="mailto:{{.}}">{{.}}</a>.{{else}}Use the contact details on Ziren's App Store page.{{end}}{{end}}

{{define "privacy"}}{{template "top" "Ziren privacy policy"}}
<h1>Ziren privacy policy</h1>
<p>Last changed December 29, 2026.</p>
<p>Ziren has no ads, no analytics, and no tracking. We don't sell your data or share it for marketing.</p>
<h2>Without an account</h2>
<p>Ziren works without signing in. Your routines, recordings, and settings then stay on your phone. If you download a sound bank, the phone asks our server for the file and sends nothing about you beyond the request itself.</p>
<h2>With an account</h2>
<p>If you sign in, we store what it takes to back up your routines and keep your devices in step:</p>
<ul>
<li>If you sign in by email: your email address. We use it only to send the sign-in emails you ask for. An address that is typed in but never signs in is erased from our server within two days, and so is the internet address it was asked from, which we keep that long to stop abuse.</li>
<li>If you sign in with Apple: the user ID Apple gives us for you. The app doesn't ask Apple for your name or email. We also keep a sign-in token from Apple, only to end Ziren's link with your Apple Account if you delete your account.</li>
<li>The name you type in Settings, if you add one.</li>
<li>Your packs, routines, exercises, and settings, including your vocal range.</li>
<li>Cues you record, and audio or video you add to an exercise.</li>
</ul>
<h2>Packs you share</h2>
<p>If you turn on Share in Discover for a pack, anyone can see it: its name, its routines and exercises with their text, and the name you typed in Settings. It also carries a code that is the same on all your packs, so someone can block you; the code doesn't say who you are. Your recordings, videos, and vocal range are not shared. Turn it off and the pack leaves Discover the next time the app syncs.</p>
<h2>Reporting and blocking</h2>
<p>When you report a shared pack, we store the pack, the reason, how many times it was reported, and when. We don't store who reported it. The report reaches us by email, with what the pack says. The singers you block are remembered only on your phone. Blocking one also reports the pack you were looking at.</p>
<h2>The microphone</h2>
<p>Ziren listens only when you record a cue or sing to find your range. What you sing to find your range is worked out on the phone and is never saved or sent. A cue you record is saved on the phone, and backed up if you are signed in.</p>
<h2>Claude</h2>
<p>If you connect Claude, it can read, make, change, and delete your packs, routines, and exercises, and see your vocal range. It can't hear your recordings. Anthropic handles what Claude reads under its own privacy policy. To end the connection, open Settings, Connect Claude, and tap Disconnect Claude.</p>
<h2>Where it is kept</h2>
<p>Our server runs on Fly.io. Recordings and videos are kept in Cloudflare R2 storage. Resend delivers our sign-in emails, so it handles your address. These companies handle the data for us. The server also logs each request's path, time, and result to keep the service running, and the internet address of anyone who types a wrong Claude connection code, to stop guessing.</p>
<p>Fly.io also copies the server's disk once a day, so we can recover from a failure, and deletes each copy after 30 days. Anything erased from the server stays in those copies until then.</p>
<h2>Deleting your data</h2>
<p>Packs, routines, and exercises you delete in the app are erased from the server after 30 days. Recordings and videos stay in storage until you delete your account. To erase everything, open Settings and tap Delete account. Your account and synced routines are erased from our server at once, and your files are normally gone from storage within a day. If you signed in with Apple, we also tell Apple to remove Ziren from the apps you sign in to. The routines on your phone stay until you delete the app.</p>
<h2>Questions</h2>
<p>{{template "contact" .}}</p>
</html>{{end}}

{{define "support"}}{{template "top" "Ziren support"}}
<h1>Ziren support</h1>
<p>{{template "contact" .}} Say which iPhone you have and what happened.</p>
<h2>I can't hear anything</h2>
<p>Check the volume and where the sound is going: open Control Center and look at the audio output.</p>
<h2>The notes are too high or too low</h2>
<p>Open Settings and set your lowest and highest note, or tap Sing to find it. Then open the exercise and change where its pattern starts and ends.</p>
<h2>Start a routine without touching the phone</h2>
<p>Say “Hey Siri, warm up with Ziren”, or add the Ziren widget to your Home Screen or Lock Screen.</p>
<h2>My sign-in email doesn't arrive</h2>
<p>Look in your junk mail for a message from Ziren. If it isn't there, check the address you typed and tap Send again. If the link opens a web page, type the six-digit code in the app instead. A code works for 10 minutes, on the phone that asked for it.</p>
<h2>Connect Claude</h2>
<p>Sign in, then open Settings, Connect Claude, and follow the steps there.</p>
<h2 id="discover">Rules for Discover</h2>
<p>Share only packs you made or may share. No hate, harassment, sexual content, spam, or exercises meant to hurt a voice. We take down packs that break these rules, and stop singers who keep breaking them from sharing. Packs with certain offensive words are never listed.</p>
<h2>Report a pack or block a singer</h2>
<p>Open the pack in Discover and scroll down to Report pack or Block singer. To unblock someone, open Settings and look for Blocked singers. If your own pack was taken down and you think that was a mistake, write to us.</p>
<h2>Delete my account</h2>
<p>Open Settings and tap Delete account.</p>
<p><a href="/">About Ziren</a> · <a href="/privacy">Privacy policy</a></p>
</html>{{end}}`))

func sitePage(name, supportEmail string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		// no-transform keeps Cloudflare from scrambling the support address,
		// which only a script this page doesn't allow could undo.
		w.Header().Set("Cache-Control", "public, max-age=3600, no-transform")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; font-src 'self'; style-src 'unsafe-inline'; frame-ancestors 'none'")
		sitePages.ExecuteTemplate(w, name, supportEmail)
	}
}
