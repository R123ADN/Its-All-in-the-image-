# Connecting Easy Cab Builder to Supabase

This moves customers, quotes, orders, the catalogue and settings out of the browser and into one shared database. Every trade customer and every staff member then works from the same data, from any computer.

## 1. Create the project
1. Sign up at supabase.com and click **New project**. Pick the **London (eu-west-2)** region, since your customers are in the UK.
2. Choose a strong database password and keep it safe. The app doesn't need it.

## 2. Create the tables
1. In the project, open **SQL Editor**, then **New query**.
2. Paste in the whole of `supabase/schema.sql` and click **Run**. It should finish with "Success".

## 3. Login settings
In **Authentication**, then **Sign In / Providers**, then **Email**:
- Leave **Email** switched on.
- **Confirm email**: on is recommended. Customers then confirm their email address before they can log in.

In **Authentication**, then **URL Configuration**:
- Set **Site URL** to the web address where the app will live, for example `https://orders.yourdomain.co.uk`.
- Add the same address under **Redirect URLs**. The password-reset and confirm-email links send people back to this address.

## 4. Connect the app
1. Open **Project Settings**, then **API**.
2. Copy the **Project URL** and the **anon public** key into `cloud-config.js`.
3. Never use the **service_role** key in the app.

## 5. Create your own staff login
1. Go to **Authentication**, then **Users**, then **Add user**, then **Create new user**. Enter your work email and a password, and tick **Auto confirm**.
2. In **SQL Editor**, run the following, with your email in it:

```sql
insert into public.staff (auth_uid, id, role, data)
select id, 'u-admin', 'Super Admin', jsonb_build_object('name', 'Your Name', 'email', email)
from auth.users where email = 'you@yourcompany.co.uk';
```

Add each further staff member the same way. Give each one a different `id` (for example `u-sarah`) and a `role` of `Super Admin`, `Admin` or `Staff`.

## 6. First sign in, and moving your existing data over
1. Open the app and go to the **Admin** sign in. Log in with the staff account from step 5.
   - On the first staff sign in, the built-in catalogue, colours and door ranges are saved to the database automatically.
2. Do you have customers, quotes or orders saved in your browser from the prototype? If so, open the app in that same browser and go to **Admin**, then **Settings**. Click **Upload this browser's data**.
   - This copies everything across and continues the quote and order numbers from the highest one already used.
   - Demo customers and quotes come across too if they are still in that browser. Delete them afterwards, or reset the demo data before uploading.
3. Existing customers then sign up on the website **with the same email**, and their login is linked to their record automatically.

## 7. Put the app on the web
Upload these files to any static host, such as Netlify, Vercel or Cloudflare Pages:
- `index.html`
- `cloud-config.js`
- `its-logo.png`

Use the address you set in step 3.

## 8. Staff logins from Admin (the staff-admin function)
This lets a Super Admin add staff, change their role, set a new password or turn their access off from **Admin > Users**, without going into Supabase.
1. In Supabase open **Edge Functions**, then **Deploy a new function**, then **Via Editor**.
2. Name it exactly `staff-admin`.
3. Replace the example code with the whole of `supabase/functions/staff-admin/index.ts`, then click **Deploy function**.
4. After it deploys, open the function's **Details** or **Settings** and switch **Verify JWT** (or "Enforce JWT") **off**. The function checks the signed-in Super Admin itself, and the built-in check can reject logins on newer projects.

The function runs on Supabase's servers with the private service key, which Supabase provides to it automatically. That key is never in the website. Only a signed-in, active **Super Admin** can use it.

## How access works
| Who | Can see | Can change |
|---|---|---|
| Trade customer | Only their own account, quotes, orders and messages, plus the catalogue | Their own details (not their discount or account status), their quotes while they are Draft, Submitted or Revision Required, and new orders |
| Staff | Everything | Everything, including the catalogue, prices and settings |

Quote and order numbers are given by the database, so two customers ordering at the same moment can never get the same number.

## Things to know
- **Plan size.** The free plan holds 500 MB of database, enough for many thousands of orders. Move to the Pro plan (about $25 a month) before going live: it adds daily backups and the project never pauses.
- **Prices are worked out in the browser.** A technically skilled customer could alter a price before submitting an order. Staff still review every order (Submitted, then Under Review, then Approved), so check the totals there. Working prices out on the server can be added later.
- **Attachments.** Files attached to quotes are stored inside the quote record. That works, but large files make quotes slower to load. Moving them to Supabase Storage is a good next step.
- **Staff passwords.** The staff list in Admin no longer holds passwords. Staff logins are managed in Supabase as in step 5.
- **Guest mode.** Work done as a guest isn't saved to the database.
