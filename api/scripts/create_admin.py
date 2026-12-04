"""Create (or promote) an admin account. Run from the api/ folder:

    python -m scripts.create_admin --email admin@example.com --name "Admin · Zara"

The password is asked for interactively. Admins still enrol in two-step
sign-in on first portal sign-in.
"""
import argparse
import getpass
import sys

from app.firebase import fb_auth


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--email", required=True)
    ap.add_argument("--name", required=True)
    args = ap.parse_args()
    a = fb_auth()

    try:
        user = a.get_user_by_email(args.email)
        if (user.custom_claims or {}).get("role") not in (None, "admin"):
            sys.exit(f"{args.email} already has role {user.custom_claims['role']}; one email has one role.")
        print(f"Promoting existing account {user.uid}")
    except a.UserNotFoundError:
        pw = getpass.getpass("Password (12+ characters): ")
        if len(pw) < 12:
            sys.exit("Password must be at least 12 characters.")
        user = a.create_user(email=args.email, password=pw, display_name=args.name, email_verified=True)
        print(f"Created {user.uid}")

    a.update_user(user.uid, display_name=args.name, email_verified=True)
    a.set_custom_user_claims(user.uid, {"role": "admin"})
    print("Role set to admin. Sign in at the portal and set up two-step sign-in.")


if __name__ == "__main__":
    main()
