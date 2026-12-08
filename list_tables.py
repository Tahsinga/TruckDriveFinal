import sqlite3
conn=sqlite3.connect('C:/Users/TASHINGA/Downloads/freight_backend/freight_backend/db.sqlite3')
cur=conn.cursor()
cur.execute("SELECT name FROM sqlite_master WHERE type='table'")
print(cur.fetchall())
conn.close()
