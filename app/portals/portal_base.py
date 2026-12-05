from PyQt5.QtCore import Qt, pyqtSignal
from PyQt5.QtWidgets import (QDialog, QFormLayout, QHBoxLayout, QLabel, QLineEdit,
                             QMainWindow, QPushButton, QTabWidget, QVBoxLayout, QWidget)

from app.db import DBError, hash_password
from app.ui.ui_common import SqlLogDock, error, info, secondary


class PortalWindow(QMainWindow):
    logout = pyqtSignal()

    def __init__(self, database, user, portal_name):
        super().__init__()
        self.db = database
        self.user = user
        self.setWindowTitle(f"PUUMS - {portal_name}")
        self.resize(1280, 860)

        central = QWidget()
        lay = QVBoxLayout(central)
        top = QHBoxLayout()
        brand = QLabel(f"<b>PUUMS</b> &nbsp;·&nbsp; {portal_name}")
        who = QLabel(f"{user.get('name', user['username'])}  ({user['role']})")
        who.setObjectName("muted")
        self.sql_btn = secondary(QPushButton("Hide SQL"))
        self.sql_btn.clicked.connect(self._toggle_sql)
        prof = secondary(QPushButton("Profile"))
        prof.clicked.connect(self._edit_profile)
        out = secondary(QPushButton("Log out"))
        out.clicked.connect(self._logout)
        top.addWidget(brand)
        top.addStretch()
        top.addWidget(who)
        top.addWidget(self.sql_btn)
        top.addWidget(prof)
        top.addWidget(out)
        lay.addLayout(top)

        self.tabs = QTabWidget()
        self.tabs.currentChanged.connect(self._tab_changed)
        lay.addWidget(self.tabs)
        self.setCentralWidget(central)

        self.sql_dock = SqlLogDock(self)
        self.addDockWidget(Qt.BottomDockWidgetArea, self.sql_dock)
        self.resizeDocks([self.sql_dock], [220], Qt.Vertical)

    def _toggle_sql(self):
        vis = not self.sql_dock.isVisible()
        self.sql_dock.setVisible(vis)
        self.sql_btn.setText("Hide SQL" if vis else "Show SQL")

    def _tab_changed(self, idx):
        w = self.tabs.widget(idx)
        if hasattr(w, "refresh"):
            w.refresh()

    def refresh_all(self, exclude=None):
        """Reflect updates from one screen across all sibling tabs."""
        for i in range(self.tabs.count()):
            w = self.tabs.widget(i)
            if w is not exclude and hasattr(w, "refresh"):
                w.refresh()

    def _edit_profile(self):
        uid = self.user["userId"]
        try:
            row = self.db.one("SELECT phone, email FROM Users WHERE userId = %s", (uid,))
        except DBError as e:
            error(self, e)
            return
        d = QDialog(self)
        d.setWindowTitle("Edit Profile & Password")
        f = QFormLayout(d)
        phone = QLineEdit(row[0] or "")
        email = QLineEdit(row[1] or "")
        pw = QLineEdit()
        pw.setEchoMode(QLineEdit.Password)
        pw.setPlaceholderText("Leave blank to keep current password")
        f.addRow("Phone", phone)
        f.addRow("Email", email)
        f.addRow("New Password", pw)
        save = QPushButton("Save")
        save.clicked.connect(d.accept)
        f.addRow(save)
        if d.exec_() != QDialog.Accepted:
            return
        try:
            if pw.text():
                self.db.execute(
                    "UPDATE Users SET phone=%s, email=%s, passwordHash=%s WHERE userId=%s",
                    (phone.text().strip() or None, email.text().strip() or None,
                     hash_password(pw.text()), uid))
            else:
                self.db.execute(
                    "UPDATE Users SET phone=%s, email=%s WHERE userId=%s",
                    (phone.text().strip() or None, email.text().strip() or None, uid))
            info(self, "Profile updated.")
            self.refresh_all()
        except DBError as e:
            error(self, e)

    def _logout(self):
        self.logout.emit()
        self.close()
