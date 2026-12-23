# Admin site

Next.js site for family administrators, moderators and verifiers.

- **Staging:** https://kashyap-staging-admin.vercel.app
- **Deploys:** Vercel builds a push to `feat/application-completion` when it changes this folder or a shared package. `scripts/vercel-skip-unchanged-admin.sh` skips the rest, and `agent/*` branches never deploy.
- **Commit author:** Vercel blocks a deploy whose latest commit is not by a member of its account (`samirextraa322`).
- **API access:** the browser calls `/backend/*` on this site, which forwards to `ADMIN_API_ORIGIN`, so the refresh cookie stays same-site. Chat connects directly to `NEXT_PUBLIC_SOCKET_ORIGIN`.
- **Settings:** build values live in the Vercel project, not in `vercel.json`. See step 7 of `infra/render/README.md`.
