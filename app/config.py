# SQL Server connection settings (SSMS + pyodbc, matching Lab 10)
DB_DRIVER = "ODBC Driver 17 for SQL Server"
DB_SERVER = r"localhost\SQLEXPRESS"   # or "localhost" / your SSMS server name
DB_NAME = "puums"
USE_WINDOWS_AUTH = True               # True = Windows Authentication (Trusted_Connection=yes)
DB_USER = ""                          # only used when USE_WINDOWS_AUTH = False
DB_PASSWORD = ""                      # only used when USE_WINDOWS_AUTH = False
