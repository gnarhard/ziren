package api

import (
	"context"
	"log/slog"
	"net/http"
	"time"

	"github.com/gnarhard/ziren/web/internal/r2"
	"github.com/gnarhard/ziren/web/internal/store"
)

// keepAppleToken trades the app's one-time code for the token that ends the
// Sign in with Apple link later. A failure must not stop the sign-in.
func (a *API) keepAppleToken(ctx context.Context, user, code string) {
	if a.Grants == nil || code == "" {
		return
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	token, err := a.Grants.Exchange(ctx, code)
	if err == nil {
		err = a.Store.SaveAppleToken(ctx, user, token)
	}
	if err != nil {
		a.Log.Error("sign-in: no Apple token kept, so deleting this account won't tell Apple", "user", user, "err", err)
	}
}

// deleteMe erases the singer. The database rows go at once; their files in R2
// and their Apple token are listed in the same transaction, so a bucket or an
// Apple that is down can't stop an account from being deleted or leave
// anything behind.
func (a *API) deleteMe(w http.ResponseWriter, r *http.Request) {
	user := User(r.Context())
	err := a.Store.DeleteUser(r.Context(), user, func(sha, contentType string) string {
		return blobKey(user, sha, contentType)
	})
	if err != nil {
		a.fail(w, r, err)
		return
	}
	a.Log.Info("singer deleted their account")
	w.WriteHeader(http.StatusNoContent)
	go func(ctx context.Context) {
		ctx, cancel := context.WithTimeout(ctx, 5*time.Minute)
		defer cancel()
		SweepApple(ctx, a.Store, a.Grants, a.Log)
		SweepFiles(ctx, a.Store, a.Bucket, a.Log)
	}(context.WithoutCancel(r.Context()))
}

// SweepApple revokes the Apple tokens of deleted accounts. Like SweepFiles, it
// runs right after a deletion and again every day until Apple confirms.
func SweepApple(ctx context.Context, s *store.Store, g AppleGrants, log *slog.Logger) {
	if g == nil {
		return
	}
	tokens, err := s.DoomedAppleTokens(ctx)
	if err != nil {
		log.Error("sweep: list Apple tokens", "err", err)
		return
	}
	for _, t := range tokens {
		if err := g.Revoke(ctx, t); err != nil {
			log.Error("sweep: Apple did not revoke a deleted account's token; trying again tomorrow", "err", err)
			continue
		}
		if err := s.ForgetDoomedAppleToken(ctx, t); err != nil {
			log.Error("sweep: forget Apple token", "err", err)
			return
		}
		log.Info("told Apple that an account was deleted")
	}
}

// SweepFiles deletes the files of deleted accounts from R2. It runs right
// after an account is deleted and again every day, so a failure is retried.
func SweepFiles(ctx context.Context, s *store.Store, b *r2.Bucket, log *slog.Logger) {
	if !b.Configured() {
		return
	}
	files, err := s.DoomedFiles(ctx)
	if err != nil {
		log.Error("sweep: list files", "err", err)
		return
	}
	failed := 0
	for _, f := range files {
		if err := b.Delete(ctx, f.Key); err != nil {
			failed++
			continue
		}
		// An upload link handed out just before the account was deleted still
		// works for uploadLife. Keep the file listed until then, so the next
		// sweep catches a late upload.
		if s.Now().Sub(f.Since) <= uploadLife {
			continue
		}
		if err := s.ForgetDoomedFile(ctx, f.Key); err != nil {
			log.Error("sweep: forget file", "err", err)
			return
		}
	}
	if failed > 0 {
		log.Error("sweep: some files of deleted accounts are still in R2; trying again tomorrow", "count", failed)
	}
}
