# Security demo

Let the examiner attack EmpathOS and see the attacks fail. It takes about 5 minutes.
Everything runs on this laptop. The internet is needed, because sign-in and the database are in Firebase.

**The people (all made up):** Eve is the attacker, Sara is a client, Dr. Demo is a therapist.

## 1. Before the examiner arrives

1. Start the **backend** and the **portal** as usual (`HowToRUn.md`). The tunnel isn't needed.
2. Double-click **START.bat**. It prepares the demo users and opens Bruno and the "evil website".
3. In Bruno, click **EmpathOS attacks** on the left. The top right corner must say **Laptop**.
4. Double-click **DR-DEMO-LOGIN.bat** and sign in to the portal as Dr. Demo with what it shows. The portal signs out
   after 15 minutes without use, so do this shortly before.

## 2. The demo, in this order

Click an attack, press **Send**, and look at the answer on the right. The examiner can change anything first.
The **Docs** tab of each one says what it does and what to try; **Tests** shows a green tick when the attack was stopped.

| | Attack | Where | What happens | What to say |
|---|---|---|---|---|
| 1 | SQL injection | Bruno 01 | 422 | "We have no SQL, and ids are checked before they are used." |
| 2 | NoSQL injection | Bruno 02 | 422 | "This is the version that fits our database." |
| 3 | Opening someone's record | Bruno 03, then 04 | 200 for Sara, 404 for Eve | "Same address. The server checks who is asking." |
| 4 | Reading the database directly | Bruno 06 | 403 | "Even without our server, the database has its own rules." |
| 5 | Becoming an admin | Bruno 07, then 08 | 403, then 401 | "She edits her token, but the signature no longer matches." |
| 6 | Changing the price | Bruno 09 | 409 | "The server compares it with the stored fee." |
| 7 | XSS | Bruno 10, then the portal: Clients > Eve > Shared journals | The script is shown as words | "It was saved, but the browser never runs it." |
| 8 | CSRF | Evil website, "Claim my prize" | "Please sign in again." | "We use no cookies, so another site can't act as you." |
| 9 | Clickjacking | Evil website, the box | The portal refuses to load | "Our pages can't be put inside another site." |
| 10 | Guessing the 2-step code | Bruno 11, Send 5 times | 429 on the 5th | "Locked for 5 minutes, even with the right code." |
| 11 | Flooding | Bruno 12, **last** | 429 | "600 requests a minute, then it refuses." |

Keep 10 and 11 for the end: 10 locks Dr. Demo, and 11 blocks this laptop for up to a minute.

## 3. Between examiners

Wait a minute after the flood, then double-click **RESET.bat**. It unlocks Dr. Demo and puts the data back.

## If something goes wrong

| What you see | What to do |
|---|---|
| Everything says 429 | The flood is still blocking this laptop. Wait a minute. |
| "Connection refused" | The backend isn't running. |
| Bruno says a variable is missing | Choose **Laptop** in the top right corner. |
| Nothing works, or no internet | Run the offline tests: `cd api`, then `.venv\Scripts\python -m pytest tests/unit/test_security.py -v` |

## After the viva

Double-click **REMOVE-DEMO-USERS.bat**. It deletes the three users and their data from Firebase.

## Good to know

- **Bruno** is a free, open-source app like Postman. It is used because Postman needs an account to save a list of
  requests and keeps it in its own cloud. Bruno keeps everything in this folder.
- `tools/` (the Bruno app) and `Attacks/.env` (the demo passwords) are not put on GitHub.
- The evil website can only be opened on this laptop.
