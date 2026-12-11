# Power BI project

The Monday Rush report as a Power BI Project: plain text files that Power BI Desktop opens as a
report plus its model. The data comes from the SQL views `MondayRush.Bi*` over ODBC
(`localhost:1973`, namespace `SC`). Windows only.

1. Start the stack (`docker compose up -d --wait` in the repo root) and open `MondayRush.pbip` in
   Power BI Desktop.
2. The report opens empty, because no data is stored in the project. Choose **Refresh** on the Home
   tab. When asked for the database login, pick **Database**, enter user `superuser` and password
   `SYS` (local development only), and connect. If a Native Database Query or privacy prompt shows,
   allow it.
3. Check three numbers on the "Whom do I call?" page with nothing selected: **On-time %** 82.8%,
   **Late deliveries** 286, and, after selecting Cocoa Ridge Chocolatiers, **Revenue at risk** $7,699.
   On "Can we pack the plan?" **Readiness %** is 68.1%.
4. Click a supplier in the slicer: the late shipments table and the bar chart should follow it.
5. **File > Save as**, choose the `.pbix` type, and save as `bi\MondayRush.pbix` (one folder up).

Nothing here stores the password. Desktop keeps its cache and local settings in `.pbi` folders,
which `.gitignore` leaves out of git.
