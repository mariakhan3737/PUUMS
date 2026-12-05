"""AdminPortal: Screens 9, 10, 11, 12, 17, 18."""
from PyQt5.QtCore import QDate, Qt
from PyQt5.QtGui import QColor
from PyQt5.QtWidgets import (QComboBox, QDateEdit, QDoubleSpinBox, QFormLayout, QGridLayout,
                             QGroupBox, QHBoxLayout, QLabel, QLineEdit, QPlainTextEdit,
                             QProgressBar, QPushButton, QSplitter, QTableWidgetItem,
                             QVBoxLayout, QWidget)

from app.db import DBError, hash_password
from app.portals.portal_base import PortalWindow
from app.ui.ui_common import (error, fill_table, fmt, info, kpi_card, make_table,
                       secondary, selected_row, title)


class AdminPortal(PortalWindow):
    def __init__(self, database, user):
        super().__init__(database, user, "Admin Portal")
        self.analytics = AnalyticsTab(self)
        self.tabs.addTab(self.analytics, "Analytics")
        self.tabs.addTab(TariffTab(self), "Tariff Management")
        self.tabs.addTab(ProviderRegionTab(self), "Provider && Region Setup")
        self.tabs.addTab(FleetStaffTab(self), "Fleet && Staff Configuration")
        self.tabs.addTab(TankerRatesTab(self), "Tanker Rate Configuration")
        self.tabs.addTab(BillingTab(self), "Monthly Billing Cycle")
        self.analytics.refresh()


def month_picker(default):
    d = QDateEdit(default)
    d.setDisplayFormat("MMM yyyy")
    d.setCalendarPopup(True)
    return d


def first_of(qdate):
    return f"{qdate.year()}-{qdate.month():02d}-01"


# ======================================================================
# Screen 9 - Operational Analytics Dashboard (views)
# ======================================================================
class AnalyticsTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        lay = QVBoxLayout(self)
        lay.addLayout(title("Operational Analytics Dashboard",
                            "All figures come from SQL views: vw_CollectionEfficiency, "
                            "vw_OutstandingDebt, vw_RegionalConsumption"))
        f = QHBoxLayout()
        self.month = month_picker(QDate(2026, 9, 1))
        self.month.dateChanged.connect(self.refresh)
        f.addWidget(QLabel("Billing month"))
        f.addWidget(self.month)
        f.addStretch()
        lay.addLayout(f)
        grid = QGridLayout()
        cards = {}
        for i, (key, cap) in enumerate([("billed", "Amount billed (Rs.)"),
                                        ("collected", "Revenue collected (Rs.)"),
                                        ("eff", "Collection efficiency"),
                                        ("outstanding", "Outstanding receivables, all months (Rs.)")]):
            frame, cards[key] = kpi_card(cap)
            grid.addWidget(frame, 0, i)
        self.cards = cards
        lay.addLayout(grid)
        split = QSplitter(Qt.Vertical)
        w1 = QWidget()
        l1 = QVBoxLayout(w1)
        l1.addWidget(QLabel("<b>Regional consumption heatmap</b> (units)"))
        self.heat = make_table()
        l1.addWidget(self.heat)
        w2 = QWidget()
        l2 = QVBoxLayout(w2)
        l2.addWidget(QLabel("<b>Outstanding debt by provider and region</b>"))
        self.debt = make_table()
        l2.addWidget(self.debt)
        split.addWidget(w1)
        split.addWidget(w2)
        lay.addWidget(split)

    def refresh(self):
        m = first_of(self.month.date())
        db = self.p.db
        try:
            b, c = db.one("SELECT COALESCE(SUM(amountBilled),0), COALESCE(SUM(amountCollected),0) "
                          "FROM vw_CollectionEfficiency WHERE billingMonth = ?", (m,))
            out = db.one("SELECT COALESCE(SUM(amountOutstanding),0) FROM vw_OutstandingDebt")[0]
            _, heat = db.query("SELECT regionName, electricityUnits, gasUnits, waterUnits "
                               "FROM vw_RegionalConsumption WHERE readingMonth = ? "
                               "ORDER BY regionName", (m,))
            _, debt = db.query("SELECT providerName, regionName, unpaidBills, amountOutstanding, "
                               "oldestDueDate FROM vw_OutstandingDebt ORDER BY amountOutstanding DESC")
        except DBError as e:
            error(self, e)
            return
        self.cards["billed"].setText(fmt(b))
        self.cards["collected"].setText(fmt(c))
        self.cards["eff"].setText(f"{(100 * c / b):.1f}%" if b else "-")
        self.cards["outstanding"].setText(fmt(out))
        fill_table(self.heat, ["Region", "Electricity", "Gas", "Piped Water"], heat)
        for col in (1, 2, 3):                        # colour cells by intensity
            vals = [float(r[col]) for r in heat]
            hi = max(vals) if vals and max(vals) > 0 else 1
            for r, v in enumerate(vals):
                a = int(40 + 160 * v / hi) if v else 0
                self.heat.item(r, col).setBackground(QColor(74, 42, 107, a))
        fill_table(self.debt, ["Provider", "Region", "Unpaid Bills", "Amount Outstanding (Rs.)",
                               "Oldest Due Date"], debt)


# ======================================================================
# Screen 10 - Tariff Management (Setup Screen 1)
# ======================================================================
class TariffTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        self.current_tariff = None
        lay = QVBoxLayout(self)
        lay.addLayout(title("Tariff Management",
                            "NEPRA-style slab tariffs per provider + category; new rates are added "
                            "with a new effective date so history is preserved"))
        split = QSplitter(Qt.Horizontal)

        left = QWidget()
        ll = QVBoxLayout(left)
        self.filter = QComboBox()
        self.filter.currentIndexChanged.connect(self.load_list)
        ll.addWidget(self.filter)
        self.table = make_table()
        self.table.itemSelectionChanged.connect(self.load_selected)
        ll.addWidget(self.table)
        split.addWidget(left)

        right = QWidget()
        rl = QVBoxLayout(right)
        box = QGroupBox("Tariff")
        f = QFormLayout(box)
        self.provider = QComboBox()
        self.category = QComboBox()
        self.category.addItems(["Residential", "Commercial"])
        self.effective = QDateEdit(QDate.currentDate())
        self.effective.setCalendarPopup(True)
        self.effective.setDisplayFormat("dd MMM yyyy")
        self.fixed, self.fpa, self.gst = QDoubleSpinBox(), QDoubleSpinBox(), QDoubleSpinBox()
        for s in (self.fixed, self.fpa, self.gst):
            s.setRange(0, 100000)
            s.setDecimals(2)
        self.gst.setMaximum(100)
        f.addRow("Provider", self.provider)
        f.addRow("Category", self.category)
        f.addRow("Effective date", self.effective)
        f.addRow("Fixed charges (Rs.)", self.fixed)
        f.addRow("FPA (Rs./unit)", self.fpa)
        f.addRow("GST %", self.gst)
        rl.addWidget(box)
        sbox = QGroupBox("Slabs  (leave Max empty for 'and above')")
        sl = QVBoxLayout(sbox)
        self.slabs = make_table(["Min units", "Max units", "Rate (Rs./unit)"])
        self.slabs.setEditTriggers(self.slabs.AllEditTriggers)
        sl.addWidget(self.slabs)
        sb = QHBoxLayout()
        add = secondary(QPushButton("+ slab"))
        add.clicked.connect(lambda: self.slabs.insertRow(self.slabs.rowCount()))
        rem = secondary(QPushButton("- slab"))
        rem.clicked.connect(lambda: self.slabs.removeRow(self.slabs.rowCount() - 1))
        sb.addWidget(add)
        sb.addWidget(rem)
        sb.addStretch()
        sl.addLayout(sb)
        rl.addWidget(sbox)
        btns = QHBoxLayout()
        for text, fn in [("ADD", self.add), ("UPDATE", self.update), ("DELETE", self.delete),
                         ("Clear", self.clear)]:
            b = QPushButton(text) if text != "Clear" else secondary(QPushButton(text))
            b.clicked.connect(fn)
            btns.addWidget(b)
        rl.addLayout(btns)
        split.addWidget(right)
        split.setSizes([700, 450])
        lay.addWidget(split)

    def refresh(self):
        _, provs = self.p.db.query("SELECT providerId, providerName FROM Provider ORDER BY providerId")
        self.filter.blockSignals(True)
        self.filter.clear()
        self.filter.addItem("All providers", None)
        self.provider.clear()
        for pid, name in provs:
            self.filter.addItem(name, pid)
            self.provider.addItem(name, pid)
        self.filter.blockSignals(False)
        self.load_list()

    def load_list(self):
        pid = self.filter.currentData()
        try:
            _, rows = self.p.db.query(
                "SELECT t.tariffId, pr.providerName, t.consumerCategory, s.slabNumber, s.minUnits, "
                "       s.maxUnits, s.ratePerUnit, t.fixedCharges, t.fpaRate, t.gstPercent, t.effectiveDate "
                "FROM Tariff t JOIN TariffSlab s ON s.tariffId = t.tariffId "
                "JOIN Provider pr ON pr.providerId = t.providerId "
                "WHERE (? IS NULL OR t.providerId = ?) "
                "ORDER BY pr.providerName, t.consumerCategory, t.effectiveDate DESC, s.slabNumber",
                (pid, pid))
        except DBError as e:
            error(self, e)
            return
        fill_table(self.table, ["Tariff", "Provider", "Category", "Slab", "Min", "Max", "Rate",
                                "Fixed", "FPA", "GST %", "Effective"], rows)

    def load_selected(self):
        row = selected_row(self.table)
        if not row:
            return
        tid = row[0]
        h = self.p.db.one("SELECT providerId, consumerCategory, effectiveDate, fixedCharges, fpaRate, "
                          "gstPercent FROM Tariff WHERE tariffId = ?", (tid,))
        _, slabs = self.p.db.query("SELECT minUnits, maxUnits, ratePerUnit FROM TariffSlab "
                                   "WHERE tariffId = ? ORDER BY slabNumber", (tid,))
        self.current_tariff = tid
        self.provider.setCurrentIndex(self.provider.findData(h[0]))
        self.category.setCurrentText(h[1])
        self.effective.setDate(QDate(h[2].year, h[2].month, h[2].day))
        self.fixed.setValue(float(h[3]))
        self.fpa.setValue(float(h[4]))
        self.gst.setValue(float(h[5]))
        self.slabs.setRowCount(len(slabs))
        for r, s in enumerate(slabs):
            for c, v in enumerate(s):
                self.slabs.setItem(r, c, QTableWidgetItem("" if v is None else str(v)))

    def _slab_values(self):
        out = []
        for r in range(self.slabs.rowCount()):
            cells = [self.slabs.item(r, c).text().strip() if self.slabs.item(r, c) else ""
                     for c in range(3)]
            if not any(cells):
                continue
            try:
                out.append((int(cells[0]), int(cells[1]) if cells[1] else None, float(cells[2])))
            except ValueError:
                raise DBError(f"Slab row {r + 1}: min/max must be whole numbers and rate a number")
        if not out:
            raise DBError("Add at least one slab")
        return out

    def _header(self):
        d = self.effective.date()
        return (self.category.currentText(), self.fixed.value(), self.fpa.value(), self.gst.value(),
                f"{d.year()}-{d.month():02d}-{d.day():02d}", self.provider.currentData())

    def add(self):
        try:
            slabs = self._slab_values()
            parts = ["DECLARE @tid INT; "
                     "INSERT INTO Tariff (consumerCategory, fixedCharges, fpaRate, gstPercent, "
                     "effectiveDate, providerId) VALUES (?, ?, ?, ?, ?, ?); "
                     "SET @tid = SCOPE_IDENTITY();"]
            params = list(self._header())
            for i, (mn, mx, rate) in enumerate(slabs, 1):
                parts.append("INSERT INTO TariffSlab (tariffId, slabNumber, minUnits, maxUnits, ratePerUnit) "
                             "VALUES (@tid, ?, ?, ?, ?);")
                params.extend([i, mn, mx, rate])
            self.p.db.transaction([(" ".join(parts), tuple(params))])
            info(self, "Tariff added.")
            self.load_list()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def update(self):
        if not self.current_tariff:
            info(self, "Select a tariff row first.")
            return
        try:
            slabs = self._slab_values()
            tid = self.current_tariff
            stmts = [("UPDATE Tariff SET consumerCategory=?, fixedCharges=?, fpaRate=?, gstPercent=?, "
                      "effectiveDate=?, providerId=? WHERE tariffId=?", self._header() + (tid,)),
                     ("DELETE FROM TariffSlab WHERE tariffId = ?", (tid,))]
            for i, (mn, mx, rate) in enumerate(slabs, 1):
                stmts.append(("INSERT INTO TariffSlab (tariffId, slabNumber, minUnits, maxUnits, ratePerUnit) "
                              "VALUES (?, ?, ?, ?, ?)", (tid, i, mn, mx, rate)))
            self.p.db.transaction(stmts)
            info(self, "Tariff updated.")
            self.load_list()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def delete(self):
        if not self.current_tariff:
            info(self, "Select a tariff row first.")
            return
        try:
            self.p.db.execute("DELETE FROM Tariff WHERE tariffId = ?", (self.current_tariff,))
            self.clear()
            self.load_list()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def clear(self):
        self.current_tariff = None
        self.table.clearSelection()
        self.slabs.setRowCount(1)
        for c in range(3):
            self.slabs.setItem(0, c, QTableWidgetItem(""))
        for s in (self.fixed, self.fpa, self.gst):
            s.setValue(0)


# ======================================================================
# Screen 11 - Provider & Region Setup (Setup Screen 2)
# ======================================================================
class ProviderRegionTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        lay = QVBoxLayout(self)
        lay.addLayout(title("Provider & Region Setup"))

        pbox = QGroupBox("Utility providers")
        pl = QVBoxLayout(pbox)
        pf = QHBoxLayout()
        self.p_name, self.p_phone, self.p_dept = QLineEdit(), QLineEdit(), QLineEdit()
        self.p_type = QComboBox()
        self.p_type.addItems(["Electricity", "Gas", "Piped Water"])
        for w, ph in [(self.p_name, "Provider name"), (self.p_phone, "Contact phone"),
                      (self.p_dept, "Department")]:
            w.setPlaceholderText(ph)
        for w in (self.p_name, self.p_type, self.p_phone, self.p_dept):
            pf.addWidget(w)
        pl.addLayout(pf)
        pl.addLayout(self._buttons(self.add_provider, self.update_provider, self.delete_provider))
        self.ptable = make_table()
        self.ptable.itemSelectionChanged.connect(self.pick_provider)
        pl.addWidget(self.ptable)
        lay.addWidget(pbox)

        rbox = QGroupBox("Operating regions")
        rl = QVBoxLayout(rbox)
        rf = QHBoxLayout()
        self.r_name = QLineEdit()
        self.r_name.setPlaceholderText("Region name")
        self.r_city, self.r_prov = QComboBox(), QComboBox()
        for cb, ph in ((self.r_city, "City"), (self.r_prov, "Province")):
            cb.setEditable(True)
            cb.lineEdit().setPlaceholderText(ph)
        for w in (self.r_name, self.r_city, self.r_prov):
            rf.addWidget(w)
        rl.addLayout(rf)
        rl.addLayout(self._buttons(self.add_region, self.update_region, self.delete_region))
        self.rtable = make_table()
        self.rtable.itemSelectionChanged.connect(self.pick_region)
        rl.addWidget(self.rtable)
        lay.addWidget(rbox)

    @staticmethod
    def _buttons(add, upd, dele):
        row = QHBoxLayout()
        for text, fn in [("ADD", add), ("UPDATE", upd), ("DELETE", dele)]:
            b = QPushButton(text)
            b.clicked.connect(fn)
            row.addWidget(b)
        return row

    def refresh(self):
        try:
            _, provs = self.p.db.query(
                "SELECT pr.providerId, pr.providerName, pr.utilityType, pr.contactPhone, pr.department, "
                "       COUNT(sc.connectionId) AS connections "
                "FROM Provider pr LEFT JOIN ServiceConnection sc ON sc.providerId = pr.providerId "
                "GROUP BY pr.providerId, pr.providerName, pr.utilityType, pr.contactPhone, pr.department "
                "ORDER BY pr.providerId")
            _, regs = self.p.db.query(
                "SELECT r.regionId, r.regionName, c.cityName, c.province, COUNT(p.premiseId) AS premises "
                "FROM Region r JOIN City c ON c.cityId = r.cityId "
                "LEFT JOIN Premise p ON p.regionId = r.regionId "
                "GROUP BY r.regionId, r.regionName, c.cityName, c.province ORDER BY r.regionId")
            _, cities = self.p.db.query("SELECT DISTINCT cityName FROM City ORDER BY cityName")
            _, provs_list = self.p.db.query("SELECT DISTINCT province FROM City ORDER BY province")
        except DBError as e:
            error(self, e)
            return
        cur_c, cur_p = self.r_city.currentText(), self.r_prov.currentText()
        self.r_city.clear()
        self.r_city.addItems([c[0] for c in cities])
        if cur_c:
            self.r_city.setCurrentText(cur_c)
        self.r_prov.clear()
        self.r_prov.addItems([p[0] for p in provs_list])
        if cur_p:
            self.r_prov.setCurrentText(cur_p)
        fill_table(self.ptable, ["ID", "Provider", "Utility", "Contact", "Department", "Connections"], provs)
        fill_table(self.rtable, ["ID", "Region", "City", "Province", "Premises"], regs)

    def pick_provider(self):
        row = selected_row(self.ptable)
        if row:
            self.p_name.setText(row[1])
            self.p_type.setCurrentText(row[2])
            self.p_phone.setText(row[3] or "")
            self.p_dept.setText(row[4] or "")

    def pick_region(self):
        row = selected_row(self.rtable)
        if row:
            self.r_name.setText(row[1])
            self.r_city.setCurrentText(row[2])
            self.r_prov.setCurrentText(row[3])

    def _run(self, sql, params):
        try:
            self.p.db.execute(sql, params)
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def _pvals(self):
        return (self.p_name.text().strip(), self.p_type.currentText(),
                self.p_phone.text().strip(), self.p_dept.text().strip())

    def add_provider(self):
        self._run("INSERT INTO Provider (providerName, utilityType, contactPhone, department) "
                  "VALUES (?, ?, ?, ?)", self._pvals())

    def update_provider(self):
        row = selected_row(self.ptable)
        if row:
            self._run("UPDATE Provider SET providerName=?, utilityType=?, contactPhone=?, "
                      "department=? WHERE providerId=?", self._pvals() + (row[0],))

    def delete_provider(self):
        row = selected_row(self.ptable)
        if row:
            self._run("DELETE FROM Provider WHERE providerId = ?", (row[0],))

    def _rvals(self):
        return (self.r_name.text().strip(), self.r_city.currentText().strip(), self.r_prov.currentText().strip())

    def add_region(self):
        name, city, prov = self._rvals()
        try:
            self.p.db.transaction([(
                "IF NOT EXISTS (SELECT 1 FROM City WHERE cityName = ? AND province = ?) "
                "INSERT INTO City (cityName, province) VALUES (?, ?); "
                "DECLARE @cid INT = (SELECT cityId FROM City WHERE cityName = ? AND province = ?); "
                "INSERT INTO Region (regionName, cityId) VALUES (?, @cid);",
                (city, prov, city, prov, city, prov, name),
            )])
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def update_region(self):
        row = selected_row(self.rtable)
        if not row:
            return
        name, city, prov = self._rvals()
        try:
            self.p.db.transaction([(
                "IF NOT EXISTS (SELECT 1 FROM City WHERE cityName = ? AND province = ?) "
                "INSERT INTO City (cityName, province) VALUES (?, ?); "
                "DECLARE @cid INT = (SELECT cityId FROM City WHERE cityName = ? AND province = ?); "
                "UPDATE Region SET regionName = ?, cityId = @cid WHERE regionId = ?;",
                (city, prov, city, prov, city, prov, name, row[0]),
            )])
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def delete_region(self):
        row = selected_row(self.rtable)
        if row:
            self._run("DELETE FROM Region WHERE regionId = ?", (row[0],))


# ======================================================================
# Screen 18 - Monthly Billing Cycle (stored procedure execution)
# ======================================================================
class BillingTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        lay = QVBoxLayout(self)
        lay.addLayout(title("Execute Monthly Billing Cycle",
                            "EXEC sp_GenerateMonthlyBills → sp_CalculateCascadingTariff per connection"))
        f = QHBoxLayout()
        self.month = month_picker(QDate(2026, 10, 1))
        self.provider = QComboBox()
        run = QPushButton("Execute Billing Procedure")
        run.clicked.connect(self.run)
        f.addWidget(QLabel("Month"))
        f.addWidget(self.month)
        f.addWidget(QLabel("Provider"))
        f.addWidget(self.provider)
        f.addWidget(run)
        f.addStretch()
        lay.addLayout(f)
        self.progress = QProgressBar()
        self.progress.setValue(0)
        lay.addWidget(self.progress)
        self.log = QPlainTextEdit()
        self.log.setReadOnly(True)
        self.log.setMaximumHeight(220)
        lay.addWidget(self.log)
        lay.addWidget(QLabel("<b>Billing history</b>"))
        self.history = make_table()
        lay.addWidget(self.history)

    def refresh(self):
        _, provs = self.p.db.query("SELECT providerId, providerName FROM Provider ORDER BY providerId")
        self.provider.clear()
        self.provider.addItem("All", None)
        for pid, name in provs:
            self.provider.addItem(name, pid)
        self.load_history()

    def load_history(self):
        _, rows = self.p.db.query(
            "SELECT FORMAT(br.billingMonth, 'MMM yyyy'), COALESCE(pr.providerName, 'All'), "
            "       br.billsGenerated, br.billsSkipped, br.billsFailed, u.email, br.runAt "
            "FROM BillingRun br JOIN Users u ON u.userId = br.runByUserId "
            "LEFT JOIN Provider pr ON pr.providerId = br.providerId "
            "ORDER BY br.runAt DESC")
        fill_table(self.history, ["Month", "Provider", "Generated", "Skipped", "Failed",
                                  "Run By", "Run At"], rows)

    def run(self):
        self.progress.setValue(10)
        try:
            rows, (g, s, f) = self.p.db.call(
                "DECLARE @g INT, @s INT, @f INT; "
                "EXEC sp_GenerateMonthlyBills ?, ?, ?, @g OUTPUT, @s OUTPUT, @f OUTPUT; "
                "SELECT @g, @s, @f;",
                (first_of(self.month.date()), self.provider.currentData(), self.p.user["userId"]),
                has_out=True)
        except DBError as e:
            self.progress.setValue(0)
            error(self, e)
            return
        self.progress.setValue(100)
        self.log.setPlainText("\n".join(r[0] for r in rows))
        self.load_history()
        self.p.refresh_all(exclude=self)


# ======================================================================
# Screen 12 - Fleet & Staff Configuration (Setup Screen 3)
# ======================================================================
class FleetStaffTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        lay = QVBoxLayout(self)
        lay.addLayout(title("Fleet & Staff Configuration",
                            "Manage water tanker fleet and provision staff via sp_ProvisionEmployee"))
        split = QSplitter(Qt.Vertical)

        # Top: Tanker fleet CRUD
        fbox = QGroupBox("Water Tanker Fleet")
        fl = QVBoxLayout(fbox)
        frow = QHBoxLayout()
        self.v_no = QLineEdit()
        self.v_no.setPlaceholderText("Vehicle No (e.g. TK-305)")
        self.v_cap = QComboBox()
        self.v_cap.addItems(["1000", "2000", "5000"])
        self.v_status = QComboBox()
        self.v_status.addItems(["Available", "Busy", "Maintenance"])
        self.v_driver = QComboBox()
        self.v_maint = QDateEdit(QDate.currentDate())
        self.v_maint.setCalendarPopup(True)
        self.v_maint.setDisplayFormat("dd MMM yyyy")
        for w in (self.v_no, self.v_cap, self.v_status, self.v_driver, self.v_maint):
            frow.addWidget(w)
        fl.addLayout(frow)
        fl.addLayout(ProviderRegionTab._buttons(self.add_tanker, self.update_tanker, self.delete_tanker))
        self.ftable = make_table()
        self.ftable.itemSelectionChanged.connect(self.pick_tanker)
        fl.addWidget(self.ftable)
        split.addWidget(fbox)

        # Bottom: Staff provisioning
        sbox = QGroupBox("Staff Provisioning (Users + EmployeeProfile)")
        sl = QVBoxLayout(sbox)
        r1 = QHBoxLayout()
        self.s_first, self.s_last, self.s_phone, self.s_email, self.s_pw = (
            QLineEdit(), QLineEdit(), QLineEdit(), QLineEdit(), QLineEdit())
        self.s_pw.setEchoMode(QLineEdit.Password)
        for w, ph in [(self.s_first, "First name"), (self.s_last, "Last name"),
                      (self.s_phone, "Phone"), (self.s_email, "Email (blank for driver)"),
                      (self.s_pw, "Password (blank for driver)")]:
            w.setPlaceholderText(ph)
            r1.addWidget(w)
        sl.addLayout(r1)
        r2 = QHBoxLayout()
        self.s_job = QComboBox()
        self.s_job.addItems(["Meter Reader", "Dispatcher", "Driver", "Admin"])
        self.s_role = QComboBox()
        self.s_role.addItems(["Employee", "Admin"])
        self.s_prov = QComboBox()
        self.s_reg = QComboBox()
        prov_btn = QPushButton("Provision Staff")
        prov_btn.clicked.connect(self.provision_staff)
        for w in (self.s_job, self.s_role, self.s_prov, self.s_reg, prov_btn):
            r2.addWidget(w)
        sl.addLayout(r2)
        self.stable = make_table()
        sl.addWidget(self.stable)
        split.addWidget(sbox)

        lay.addWidget(split)

    def refresh(self):
        try:
            _, drivers = self.p.db.query(
                "SELECT u.userId, CONCAT(u.firstName, ' ', u.lastName) "
                "FROM EmployeeProfile ep JOIN Users u ON u.userId = ep.userId "
                "WHERE ep.jobTitle = 'Driver' ORDER BY u.firstName")
            _, provs = self.p.db.query("SELECT providerId, providerName FROM Provider ORDER BY providerId")
            _, regs = self.p.db.query("SELECT regionId, regionName FROM Region ORDER BY regionName")
            _, fleet = self.p.db.query(
                "SELECT t.vehicleNo, t.capacityLiters, t.status, "
                "       COALESCE(CONCAT(u.firstName, ' ', u.lastName), '-'), t.lastMaintenanceDate, t.driverUserId "
                "FROM Tanker t LEFT JOIN Users u ON u.userId = t.driverUserId ORDER BY t.vehicleNo")
            _, staff = self.p.db.query(
                "SELECT u.userId, CONCAT(u.firstName, ' ', u.lastName), COALESCE(u.email, '-'), "
                "       ep.jobTitle, u.role, COALESCE(pr.providerName, 'All'), COALESCE(r.regionName, 'All') "
                "FROM EmployeeProfile ep "
                "JOIN Users u ON u.userId = ep.userId "
                "LEFT JOIN Provider pr ON pr.providerId = ep.providerId "
                "LEFT JOIN Region r ON r.regionId = ep.regionId "
                "ORDER BY u.userId")
        except DBError as e:
            error(self, e)
            return
        self.v_driver.clear()
        self.v_driver.addItem("No driver", None)
        for uid, name in drivers:
            self.v_driver.addItem(name, uid)
        self.s_prov.clear()
        self.s_prov.addItem("All / None", None)
        for pid, name in provs:
            self.s_prov.addItem(name, pid)
        self.s_reg.clear()
        self.s_reg.addItem("All / None", None)
        for rid, name in regs:
            self.s_reg.addItem(name, rid)
        fill_table(self.ftable, ["Vehicle No", "Capacity (L)", "Status", "Driver", "Last Maint.", "DriverId"],
                   fleet, hidden=(5,))
        fill_table(self.stable, ["ID", "Name", "Email", "Job Title", "Role", "Provider", "Region"], staff)

    def pick_tanker(self):
        row = selected_row(self.ftable)
        if not row:
            return
        self.v_no.setText(row[0])
        self.v_cap.setCurrentText(str(row[1]))
        self.v_status.setCurrentText(row[2])
        idx = self.v_driver.findData(row[5])
        self.v_driver.setCurrentIndex(idx if idx >= 0 else 0)
        if row[4]:
            self.v_maint.setDate(QDate(row[4].year, row[4].month, row[4].day))

    def _maint_date(self):
        d = self.v_maint.date()
        return f"{d.year()}-{d.month():02d}-{d.day():02d}"

    def add_tanker(self):
        try:
            self.p.db.execute(
                "INSERT INTO Tanker (vehicleNo, capacityLiters, status, lastMaintenanceDate, driverUserId) "
                "VALUES (?, ?, ?, ?, ?)",
                (self.v_no.text().strip(), int(self.v_cap.currentText()), self.v_status.currentText(),
                 self._maint_date(), self.v_driver.currentData()))
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def update_tanker(self):
        row = selected_row(self.ftable)
        if not row:
            return
        try:
            self.p.db.execute(
                "UPDATE Tanker SET capacityLiters=?, status=?, lastMaintenanceDate=?, driverUserId=? "
                "WHERE vehicleNo=?",
                (int(self.v_cap.currentText()), self.v_status.currentText(),
                 self._maint_date(), self.v_driver.currentData(), row[0]))
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def delete_tanker(self):
        row = selected_row(self.ftable)
        if not row:
            return
        try:
            self.p.db.execute("DELETE FROM Tanker WHERE vehicleNo = ?", (row[0],))
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def provision_staff(self):
        first, last = self.s_first.text().strip(), self.s_last.text().strip()
        if not first or not last:
            info(self, "First and last name are required.")
            return
        email = self.s_email.text().strip() or None
        pw = self.s_pw.text()
        pw_hash = hash_password(pw) if pw else None
        try:
            self.p.db.call(
                "DECLARE @uid INT; "
                "EXEC sp_ProvisionEmployee ?, ?, ?, ?, ?, ?, ?, ?, ?, @uid OUTPUT; "
                "SELECT @uid;",
                (first, last, self.s_phone.text().strip() or None, email,
                 self.s_job.currentText(), self.s_prov.currentData(), self.s_reg.currentData(),
                 pw_hash, self.s_role.currentText()),
                has_out=True)
            for w in (self.s_first, self.s_last, self.s_phone, self.s_email, self.s_pw):
                w.clear()
            info(self, "Staff member provisioned.")
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)


# ======================================================================
# Screen 17 - Tanker Rate Configuration
# ======================================================================
class TankerRatesTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        lay = QVBoxLayout(self)
        lay.addLayout(title("Tanker Rate Configuration",
                            "Versioned water tanker pricing per provider and capacity tier"))

        box = QGroupBox("Pricing Tier")
        f = QFormLayout(box)
        self.provider = QComboBox()
        self.cap = QComboBox()
        self.cap.addItems(["1000", "2000", "5000"])
        self.base = QDoubleSpinBox()
        self.base.setRange(0, 1_000_000)
        self.base.setDecimals(2)
        self.urg = QDoubleSpinBox()
        self.urg.setRange(0, 1_000_000)
        self.urg.setDecimals(2)
        self.eff = QDateEdit(QDate.currentDate())
        self.eff.setCalendarPopup(True)
        self.eff.setDisplayFormat("dd MMM yyyy")
        f.addRow("Provider", self.provider)
        f.addRow("Capacity (L)", self.cap)
        f.addRow("Base Flat Rate (Rs.)", self.base)
        f.addRow("Urgency Surcharge (Rs.)", self.urg)
        f.addRow("Effective Date", self.eff)
        lay.addWidget(box)
        lay.addLayout(ProviderRegionTab._buttons(self.add_rate, self.update_rate, self.delete_rate))

        self.table = make_table()
        self.table.itemSelectionChanged.connect(self.pick_rate)
        lay.addWidget(self.table)

    def refresh(self):
        try:
            _, provs = self.p.db.query(
                "SELECT providerId, providerName FROM Provider "
                "WHERE utilityType = 'Piped Water' ORDER BY providerId")
            _, rows = self.p.db.query(
                "SELECT r.tankerRateId, pr.providerName, r.capacityLiters, r.baseFlatRate, "
                "       r.urgencySurcharge, r.effectiveDate, r.providerId "
                "FROM TankerRate r JOIN Provider pr ON pr.providerId = r.providerId "
                "ORDER BY pr.providerName, r.capacityLiters, r.effectiveDate DESC")
        except DBError as e:
            error(self, e)
            return
        self.provider.clear()
        for pid, name in provs:
            self.provider.addItem(name, pid)
        fill_table(self.table, ["ID", "Provider", "Capacity (L)", "Base Rate (Rs.)",
                                "Urgency Surcharge (Rs.)", "Effective Date", "ProviderId"],
                   rows, hidden=(6,))

    def pick_rate(self):
        row = selected_row(self.table)
        if not row:
            return
        idx = self.provider.findData(row[6])
        if idx >= 0:
            self.provider.setCurrentIndex(idx)
        self.cap.setCurrentText(str(row[2]))
        self.base.setValue(float(row[3]))
        self.urg.setValue(float(row[4]))
        self.eff.setDate(QDate(row[5].year, row[5].month, row[5].day))

    def _vals(self):
        d = self.eff.date()
        return (self.provider.currentData(), int(self.cap.currentText()),
                self.base.value(), self.urg.value(), f"{d.year()}-{d.month():02d}-{d.day():02d}")

    def add_rate(self):
        try:
            self.p.db.execute(
                "INSERT INTO TankerRate (providerId, capacityLiters, baseFlatRate, urgencySurcharge, effectiveDate) "
                "VALUES (?, ?, ?, ?, ?)", self._vals())
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def update_rate(self):
        row = selected_row(self.table)
        if not row:
            return
        try:
            self.p.db.execute(
                "UPDATE TankerRate SET providerId=?, capacityLiters=?, baseFlatRate=?, "
                "urgencySurcharge=?, effectiveDate=? WHERE tankerRateId=?",
                self._vals() + (row[0],))
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def delete_rate(self):
        row = selected_row(self.table)
        if not row:
            return
        try:
            self.p.db.execute("DELETE FROM TankerRate WHERE tankerRateId = ?", (row[0],))
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)
