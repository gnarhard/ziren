package api

import (
	"context"
	"errors"
	"fmt"
	"html/template"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/gnarhard/ziren/web/internal/store"
)

// Mailer sends one email, as plain text with an HTML version beside it.
type Mailer func(ctx context.Context, to, subject, text, html string) error

// EmailSignIn is what signing in by email needs besides the store.
type EmailSignIn struct {
	Base string // public origin, for the link
	Mail Mailer // nil: only the reviewer can sign in by email
	// ReviewEmail signs in with ReviewCode instead of an email, for App
	// Review. Both must be set.
	ReviewEmail, ReviewCode string
	// IP is where a request comes from, for the limits.
	IP func(*http.Request) string
	// Alert tells the owner that the day's emails are used up. May be nil.
	Alert func(ctx context.Context, subject, text string) error

	mu      sync.Mutex
	alerted time.Time
}

// MailWait is how long one email may take to send. Tests shorten it.
var MailWait = 20 * time.Second

func (a *API) emailCode(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Email string `json:"email"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	email, ok := store.NormalizeEmail(in.Email)
	if !ok {
		Error(w, http.StatusBadRequest, "bad_email", "That doesn't look like an email address. Check it and try again.")
		return
	}
	fixed := a.Email.fixedCode(email)
	if fixed == "" && a.Email.Mail == nil {
		Error(w, http.StatusServiceUnavailable, "email_unavailable", "Signing in by email isn't available right now. Sign in with Apple instead.")
		return
	}
	request, code, err := a.Store.NewEmailRequest(r.Context(), email, a.Email.IP(r), fixed)
	switch {
	case errors.Is(err, store.ErrTooMany):
		Error(w, http.StatusTooManyRequests, "too_many", "Too many sign-in emails. Use the newest one, or try again later.")
		return
	case errors.Is(err, store.ErrMailFull):
		a.mailFull(r.Context())
		Error(w, http.StatusTooManyRequests, "too_many", "Ziren has sent all its sign-in emails for today. Try again tomorrow, or sign in with Apple.")
		return
	case err != nil:
		a.fail(w, r, err)
		return
	}
	if fixed == "" {
		// The singer waits for this, and it goes on if they stop waiting.
		ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), MailWait)
		defer cancel()
		subject, text, html := signInEmail(a.Email.Base, code)
		if err := a.Email.Mail(ctx, email, subject, text, html); err != nil {
			// Mail servers like to repeat the address; the log doesn't need it.
			a.Log.Error("the sign-in email didn't go", "err", strings.ReplaceAll(err.Error(), email, "(address)"))
			// Not ctx: if the mail took too long, that has run out.
			if err := a.Store.DropEmailRequest(context.WithoutCancel(ctx), request); err != nil {
				a.Log.Error("dropping a sign-in request", "err", err)
			}
			Error(w, http.StatusServiceUnavailable, "email_unavailable", "The email didn't go. Check the address and try again.")
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"request": request, "expires_in": int(store.EmailCodeLife.Seconds())})
}

func (a *API) signInEmailCode(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Request string `json:"request"`
		Code    string `json:"code"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	user, err := a.Store.TakeEmailCode(r.Context(), in.Request, in.Code)
	switch {
	case errors.Is(err, store.ErrBadCode):
		Error(w, http.StatusUnauthorized, "bad_code", "That's not the code. Check the newest email from Ziren and try again.")
		return
	case errors.Is(err, store.ErrCodeExpired):
		Error(w, http.StatusUnauthorized, "code_expired", "That code doesn't work any more. Send a new email.")
		return
	case err != nil:
		a.fail(w, r, err)
		return
	}
	if err := a.seedSinger(r.Context(), user); err != nil {
		a.fail(w, r, err)
		return
	}
	a.issue(w, r, user)
}

func (e *EmailSignIn) fixedCode(email string) string {
	if review, ok := store.NormalizeEmail(e.ReviewEmail); ok && review == email {
		return strings.TrimSpace(e.ReviewCode)
	}
	return ""
}

// mailFull tells the owner, once a day, that no more sign-in emails go out.
func (a *API) mailFull(ctx context.Context) {
	a.Log.Warn("the day's sign-in emails are used up", "limit", store.EmailsPerDay)
	e := a.Email
	if e.Alert == nil {
		return
	}
	e.mu.Lock()
	now := a.Store.Now()
	due := e.alerted.IsZero() || now.Sub(e.alerted) >= 24*time.Hour
	if due {
		e.alerted = now
	}
	e.mu.Unlock()
	if !due {
		return
	}
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), MailWait)
	defer cancel()
	text := fmt.Sprintf("Ziren sent %d sign-in emails in 24 hours, which is its limit. Until some of those are a day old, singers can only sign in with Apple.\n\n"+
		"If this is real interest, move Resend to a paid plan and raise EmailsPerDay in the ziren repo. If it looks like abuse, the server's log shows how many were asked for.\n", store.EmailsPerDay)
	if err := e.Alert(ctx, "Ziren is out of sign-in emails for today", text); err != nil {
		a.Log.Error("telling the owner about sign-in emails", "err", err)
	}
}

// The link has the code after "#", which browsers keep to themselves, so it
// never reaches a server's log.
var signInHTML = template.Must(template.New("mail").Parse(`<!doctype html>
<html lang="en"><body style="margin:0;padding:32px 20px;background:#D9A060;color:#1A1612;font:17px/1.5 -apple-system,system-ui,sans-serif">
<p style="margin:0 0 20px">Tap to sign in on the iPhone where you asked for this email.</p>
<p style="margin:0 0 24px"><a href="{{.Link}}" style="display:inline-block;padding:14px 28px;border-radius:14px;background:#1A1612;color:#F4EAD8;font-weight:700;text-decoration:none">Sign in to Ziren</a></p>
<p style="margin:0 0 4px">Or type this code in Ziren:</p>
<p style="margin:0 0 24px;font-size:28px;font-weight:700;letter-spacing:4px">{{.Code}}</p>
<p style="margin:0;font-size:14px">It works once, for 10 minutes. If you didn't ask for it, ignore this email: nobody can sign in without your code.</p>
</body></html>
`))

func signInEmail(base, code string) (subject, text, html string) {
	link := base + "/signin#" + code
	var b strings.Builder
	signInHTML.Execute(&b, map[string]string{"Link": link, "Code": code})
	return "Your Ziren sign-in code is " + code,
		"Open this link on the iPhone where you asked for this email:\n\n" + link + "\n\nOr type this code in Ziren: " + code +
			"\n\nIt works once, for 10 minutes. If you didn't ask for it, ignore this email: nobody can sign in without your code.\n",
		b.String()
}
