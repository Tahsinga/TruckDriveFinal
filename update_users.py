import sqlite3
DB='C:/Users/TASHINGA/Downloads/freight_backend/freight_backend/db.sqlite3'
conn=sqlite3.connect(DB)
cur=conn.cursor()
updates=[
    ("Driver", "One", "Harare@example.com", "+263771000000", "Harare Transport", 1, 1, 'ID123456', 'LIC123456', 'Harare'),
    ("Shipper", "One", "Harare1@example.com", "+263771000001", "Harare Shipping", 1, 1, 'ID654321', '', 'Harare1'),
]
for first, last, email, phone, company, is_verified, is_email_verified, nid, lic, username in updates:
    cur.execute("SELECT id FROM accounts_user WHERE username=?", (username,))
    row=cur.fetchone()
    if not row:
        print('User', username, 'not found')
        continue
    user_id=row[0]
    cur.execute(
        "UPDATE accounts_user SET first_name=?, last_name=?, email=?, phone=?, company_name=?, is_verified=?, is_email_verified=?, national_id_number=?, license_number=? WHERE id=?",
        (first, last, email, phone, company, is_verified, is_email_verified, nid, lic, user_id)
    )
    print('Updated', username)
conn.commit()
# Print resulting users
cur.execute("SELECT username, first_name, last_name, email, phone, company_name, is_verified, is_email_verified, national_id_number, license_number FROM accounts_user WHERE username IN ('Harare','Harare1')")
for r in cur.fetchall():
    print(r)
conn.close()
