CHIX & CRUNCH POS — CLOUD VERSION

WHAT THIS VERSION DOES
- Supabase email/password login for owner and cashiers.
- New self-service accounts are created as cashiers (never owner).
- Owner-only inventory editing, product photos, and all-sales reporting.
- Cashiers can make sales and manage their own shifts.
- Sales and inventory are stored in Supabase and shared across signed-in devices.
- Checkout runs through a database function that checks stock and deducts it atomically.
- 20% Senior Citizen/PWD discount with customer name and ID number.
- End-shift report and CSV export.

IMPORTANT — FIRST-TIME SETUP
1. Open your Supabase project: https://ztcznjrxxjjadgbgtgoj.supabase.co
2. Open SQL Editor, create a new query, and run the COMPLETE file named schema.sql included in this ZIP.
3. Confirm the query completes successfully before publishing the app.
4. Your existing owner account/profile is preserved. The owner profile must have role exactly 'owner'.
5. New accounts created from the app are assigned role 'cashier' automatically. Confirm email if Supabase requires it.
6. Upload ALL files in this ZIP to the ROOT of your existing GitHub Pages repository, replacing the old app files. Do not upload the ZIP itself.
7. Open your GitHub Pages site in Chrome. Sign in with the existing owner account.

DATABASE SAFETY
- This version uses new tables named pos_products, pos_sales, and pos_shifts. It does not delete the earlier products, sales, or shifts tables.
- Do not share your Supabase secret/service_role key. The app contains only the publishable key.
- Do not delete your old local/browser records until you have checked the cloud version and exported any records you need. Old local records are not automatically imported.
- Product images are stored in the database as compressed image data; keep images small.

TEST BEFORE REAL SALES
- Sign in as owner; confirm the five starter products appear if the new cloud products table was empty.
- Create a test cashier account and confirm it cannot see Inventory or Sales tabs.
- Make a small test sale and verify stock decreases and the sale appears in the owner's Sales tab.
- End a test shift and verify the report.
- Only use for live transactions after these checks pass.
