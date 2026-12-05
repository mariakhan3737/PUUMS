"""EmployeePortal: Screens 6, 7, and 8."""
from PyQt5.QtCore import QDate, Qt
from PyQt5.QtWidgets import (QComboBox, QDateEdit, QDoubleSpinBox, QFormLayout, QGroupBox,
                             QHBoxLayout, QLabel, QLineEdit, QPushButton, QSplitter,
                             QVBoxLayout, QWidget)

from app.db import DBError
from app.portals.portal_base import PortalWindow
from app.ui.ui_common import (error, fill_table, fmt, info, kpi_card, make_table,
                       secondary, selected_row, show_complaint_history, title)


class EmployeePortal(PortalWindow):
    def __init__(self, database, user):
        super().__init__(database, user, "Employee Portal")
        scope = database.one(
            "SELECT r.regionName, p.providerName, p.utilityType FROM EmployeeProfile e "
            "LEFT JOIN Region r ON r.regionId = e.regionId "
            "LEFT JOIN Provider p ON p.providerId = e.providerId WHERE e.userId = ?",
            (user["userId"],))
        user["scope"] = f"{scope[1]} ({scope[2]}) · {scope[0]}"
        self.queue = TaskQueueTab(self)
        self.reading = MeterReadingTab(self)
        self.dispatch = DispatchUpdateTab(self)
        self.tabs.addTab(self.queue, "Task Queue")
        self.tabs.addTab(self.reading, "Meter Reading")
        self.tabs.addTab(self.dispatch, "Request && Dispatch Update")
        self.queue.refresh()


# ======================================================================
# Screen 6 - Employee Operations Queue (vw_EmployeeTaskQueue)
# ======================================================================
class TaskQueueTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        lay = QVBoxLayout(self)
        lay.addLayout(title("Employee Operations Queue",
                            f"{portal.user['name']} · {portal.user['jobRole']} · {portal.user['scope']}"))
        cards = QHBoxLayout()
        f1, self.k_open = kpi_card("Open / in-progress complaints")
        f2, self.k_pending = kpi_card("Pending tanker requests")
        f3, self.k_disp = kpi_card("Tankers dispatched")
        for f in (f1, f2, f3):
            cards.addWidget(f)
        lay.addLayout(cards)
        lay.addWidget(QLabel("<b>Tasks for my region and provider</b>"))
        self.table = make_table()
        lay.addWidget(self.table)

    def refresh(self):
        u = self.p.user
        try:
            _, rows = self.p.db.query(
                "SELECT taskRef, customer, taskType, area, status, taskDate "
                "FROM vw_EmployeeTaskQueue WHERE regionId = ? AND providerId = ? "
                "ORDER BY taskDate", (u["regionId"], u["providerId"]))
        except DBError as e:
            error(self, e)
            return
        fill_table(self.table, ["ID", "Customer", "Request", "Area", "Status", "Date"], rows)
        self.k_open.setText(str(sum(1 for r in rows if r[2] == "Complaint")))
        self.k_pending.setText(str(sum(1 for r in rows if r[2] == "Water Tanker" and r[4] == "Pending")))
        self.k_disp.setText(str(sum(1 for r in rows if r[4] == "Dispatched")))


# ======================================================================
# Screen 7 - Manual Meter Reading Entry
# ======================================================================
class MeterReadingTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        self.conn = None
        lay = QVBoxLayout(self)
        lay.addLayout(title("Meter Reading Entry",
                            f"Only connections for {portal.user['scope']} can be found "
                            "(water tankers are not metered)"))
        s = QHBoxLayout()
        self.conn_box = QComboBox()
        self.conn_box.setEditable(True)
        self.conn_box.setInsertPolicy(QComboBox.NoInsert)
        self.conn_box.lineEdit().setPlaceholderText("Select or type Consumer No. / Meter No.")
        self.conn_box.currentIndexChanged.connect(self.lookup)
        btn = QPushButton("Load")
        btn.clicked.connect(self.lookup)
        s.addWidget(self.conn_box, 1)
        s.addWidget(btn)
        lay.addLayout(s)

        box = QGroupBox("Connection")
        self.details = QFormLayout(box)
        self.lbl = {}
        for k in ["Customer", "Provider", "Consumer / Meter", "Premise", "Last reading"]:
            self.lbl[k] = QLabel("-")
            self.details.addRow(k, self.lbl[k])
        lay.addWidget(box)

        entry = QGroupBox("New reading")
        ef = QFormLayout(entry)
        self.month = QDateEdit(QDate.currentDate().addMonths(-1))
        self.month.setDisplayFormat("MMM yyyy")
        self.month.setCalendarPopup(True)
        self.value = QDoubleSpinBox()
        self.value.setRange(0, 99_999_999)
        self.value.setDecimals(2)
        ef.addRow("Reading month", self.month)
        ef.addRow("Current reading", self.value)
        self.save_btn = QPushButton("Save Reading")
        self.save_btn.setEnabled(False)
        self.save_btn.clicked.connect(self.save)
        ef.addRow(self.save_btn)
        lay.addWidget(entry)

        lay.addWidget(QLabel("<b>Reading history for this connection</b> "
                             "(previous reading is filled in by trg_validate_meter_reading)"))
        self.history = make_table()
        lay.addWidget(self.history)

    def refresh(self):
        u = self.p.user
        prev_cid = self.conn
        try:
            _, rows = self.p.db.query(
                "SELECT sc.connectionId, CONCAT(sc.consumerNo, ' / ', sc.meterNo, ' · ', "
                "       u.firstName, ' ', u.lastName, ' · ', pa.area) "
                "FROM ServiceConnection sc "
                "JOIN vw_PremiseAddress pa ON pa.premiseId = sc.premiseId "
                "JOIN Users u ON u.userId = pa.ownerUserId "
                "WHERE sc.providerId = ? AND pa.regionId = ? AND sc.status = 'Active' "
                "ORDER BY sc.consumerNo",
                (u["providerId"], u["regionId"]))
        except DBError as e:
            error(self, e)
            return
        self.conn_box.blockSignals(True)
        self.conn_box.clear()
        for cid, label in rows:
            self.conn_box.addItem(label, cid)
        if prev_cid is not None:
            idx = self.conn_box.findData(prev_cid)
            if idx >= 0:
                self.conn_box.setCurrentIndex(idx)
        self.conn_box.blockSignals(False)
        if self.conn_box.count() > 0:
            self.lookup()

    def lookup(self):
        cid = self.conn_box.currentData()
        key = self.conn_box.currentText().strip()
        u = self.p.user
        try:
            if cid is not None and self.conn_box.itemText(self.conn_box.currentIndex()) == key:
                row = self.p.db.one(
                    "SELECT sc.connectionId, CONCAT(u.firstName, ' ', u.lastName), pr.providerName, "
                    "       sc.consumerNo, sc.meterNo, pa.fullAddress, "
                    "       (SELECT TOP 1 currentReading FROM MeterReading m WHERE m.connectionId = sc.connectionId "
                    "         ORDER BY readingMonth DESC), "
                    "       (SELECT TOP 1 readingMonth FROM MeterReading m WHERE m.connectionId = sc.connectionId "
                    "         ORDER BY readingMonth DESC) "
                    "FROM ServiceConnection sc "
                    "JOIN Provider pr ON pr.providerId = sc.providerId "
                    "JOIN vw_PremiseAddress pa ON pa.premiseId = sc.premiseId "
                    "JOIN Users u ON u.userId = pa.ownerUserId "
                    "WHERE sc.connectionId = ?", (cid,))
            else:
                row = self.p.db.one(
                    "SELECT sc.connectionId, CONCAT(u.firstName, ' ', u.lastName), pr.providerName, "
                    "       sc.consumerNo, sc.meterNo, pa.fullAddress, "
                    "       (SELECT TOP 1 currentReading FROM MeterReading m WHERE m.connectionId = sc.connectionId "
                    "         ORDER BY readingMonth DESC), "
                    "       (SELECT TOP 1 readingMonth FROM MeterReading m WHERE m.connectionId = sc.connectionId "
                    "         ORDER BY readingMonth DESC) "
                    "FROM ServiceConnection sc "
                    "JOIN Provider pr ON pr.providerId = sc.providerId "
                    "JOIN vw_PremiseAddress pa ON pa.premiseId = sc.premiseId "
                    "JOIN Users u ON u.userId = pa.ownerUserId "
                    "WHERE (sc.consumerNo = ? OR sc.meterNo = ?) "
                    "  AND sc.providerId = ? AND pa.regionId = ? AND sc.status = 'Active'",
                    (key, key, u["providerId"], u["regionId"]))
        except DBError as e:
            error(self, e)
            return
        if not row:
            self.conn = None
            self.save_btn.setEnabled(False)
            info(self, "No active connection with that number in your provider/region.")
            return
        self.conn = row[0]
        self.lbl["Customer"].setText(row[1])
        self.lbl["Provider"].setText(row[2])
        self.lbl["Consumer / Meter"].setText(f"{row[3]}  /  {row[4]}")
        self.lbl["Premise"].setText(row[5])
        last = f"{fmt(row[6])} ({row[7].strftime('%b %Y')})" if row[6] is not None else "none"
        self.lbl["Last reading"].setText(last)
        if row[7]:
            self.month.setDate(QDate(row[7].year, row[7].month, 1).addMonths(1))
        self.value.setValue(float(row[6] or 0))
        self.save_btn.setEnabled(True)
        self.load_history()

    def load_history(self):
        _, rows = self.p.db.query(
            "SELECT FORMAT(mru.readingMonth, 'MMM yyyy'), mru.readingDate, mru.previousReading, "
            "       mru.currentReading, mru.unitsConsumed, CONCAT(u.firstName, ' ', u.lastName) "
            "FROM vw_MeterReadingUsage mru JOIN Users u ON u.userId = mru.recordedByUserId "
            "WHERE mru.connectionId = ? ORDER BY mru.readingMonth DESC", (self.conn,))
        fill_table(self.history, ["Month", "Entered", "Previous", "Current", "Units", "Entered by"], rows)

    def save(self):
        d = self.month.date()
        try:
            self.p.db.execute(
                "INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId) "
                "VALUES (?, CAST(GETDATE() AS DATE), ?, ?, ?)",
                (f"{d.year()}-{d.month():02d}-01", round(self.value.value(), 2),
                 self.conn, self.p.user["userId"]))
            info(self, "Reading saved.")
            self.lookup()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)


# ======================================================================
# Screen 8 - Request & Dispatch Update (Tanker Dispatch + Complaints)
# ======================================================================
class DispatchUpdateTab(QWidget):
    def __init__(self, portal):
        super().__init__()
        self.p = portal
        lay = QVBoxLayout(self)
        lay.addLayout(title("Request & Dispatch Update",
                            f"{portal.user['scope']} · sp_AssignTanker, trg_tanker_status_sync, "
                            "trg_complaint_status_log"))
        split = QSplitter(Qt.Vertical)

        # Top: Tanker dispatch & delivery
        tbox = QGroupBox("Water Tanker Requests (Pending / Dispatched)")
        tl = QVBoxLayout(tbox)
        self.req_table = make_table()
        self.req_table.itemSelectionChanged.connect(self._load_matching_tankers)
        tl.addWidget(self.req_table)
        trow = QHBoxLayout()
        self.tanker_box = QComboBox()
        disp_btn = QPushButton("Dispatch Tanker")
        disp_btn.clicked.connect(self.dispatch_tanker)
        deliv_btn = secondary(QPushButton("Mark Delivered"))
        deliv_btn.clicked.connect(lambda: self._set_req_status("Delivered"))
        canc_btn = secondary(QPushButton("Cancel Request"))
        canc_btn.clicked.connect(lambda: self._set_req_status("Cancelled"))
        trow.addWidget(QLabel("Available Tanker"))
        trow.addWidget(self.tanker_box, 1)
        trow.addWidget(disp_btn)
        trow.addWidget(deliv_btn)
        trow.addWidget(canc_btn)
        tl.addLayout(trow)
        split.addWidget(tbox)

        # Bottom: Complaint resolution
        cbox = QGroupBox("Complaints (Open / In Progress)")
        cl = QVBoxLayout(cbox)
        self.cmp_table = make_table()
        self.cmp_table.itemSelectionChanged.connect(self._pick_complaint)
        self.cmp_table.doubleClicked.connect(self.view_history)
        cl.addWidget(self.cmp_table)
        crow = QHBoxLayout()
        self.cmp_status = QComboBox()
        self.cmp_status.addItems(["In Progress", "Resolved"])
        self.cmp_notes = QLineEdit()
        self.cmp_notes.setPlaceholderText("Resolution / progress notes...")
        upd_btn = QPushButton("Update Complaint")
        upd_btn.clicked.connect(self.update_complaint)
        hist_btn = secondary(QPushButton("Audit History"))
        hist_btn.clicked.connect(self.view_history)
        crow.addWidget(QLabel("Status"))
        crow.addWidget(self.cmp_status)
        crow.addWidget(self.cmp_notes, 1)
        crow.addWidget(upd_btn)
        crow.addWidget(hist_btn)
        cl.addLayout(crow)
        split.addWidget(cbox)

        lay.addWidget(split)

    def refresh(self):
        u = self.p.user
        try:
            _, reqs = self.p.db.query(
                "SELECT tr.requestId, CONCAT(cu.firstName, ' ', cu.lastName), pa.fullAddress, "
                "       r.capacityLiters, tr.urgency, tr.deliveryDate, COALESCE(tr.vehicleNo, '-'), tr.status "
                "FROM TankerRequest tr "
                "JOIN vw_PremiseAddress pa ON pa.premiseId   = tr.premiseId "
                "JOIN Users cu             ON cu.userId      = pa.ownerUserId "
                "JOIN TankerRate r         ON r.tankerRateId = tr.tankerRateId "
                "WHERE pa.regionId = ? AND r.providerId = ? AND tr.status IN ('Pending','Dispatched') "
                "ORDER BY tr.deliveryDate, tr.requestId", (u["regionId"], u["providerId"]))
            _, cmps = self.p.db.query(
                "SELECT c.ticketId, CONCAT(cu.firstName, ' ', cu.lastName), pa.area, "
                "       c.category, c.description, c.status, COALESCE(c.resolutionNotes, '') "
                "FROM Complaint c "
                "JOIN ServiceConnection sc ON sc.connectionId = c.connectionId "
                "JOIN vw_PremiseAddress pa ON pa.premiseId    = sc.premiseId "
                "JOIN Users cu             ON cu.userId       = pa.ownerUserId "
                "WHERE pa.regionId = ? AND sc.providerId = ? AND c.status <> 'Resolved' "
                "ORDER BY c.filingDate", (u["regionId"], u["providerId"]))
        except DBError as e:
            error(self, e)
            return
        fill_table(self.req_table, ["Req #", "Customer", "Address", "Capacity (L)", "Urgency",
                                    "Delivery Date", "Vehicle", "Status"], reqs)
        fill_table(self.cmp_table, ["Ticket #", "Customer", "Area", "Category", "Description",
                                    "Status", "Notes"], cmps)
        self._load_matching_tankers()

    def _load_matching_tankers(self):
        self.tanker_box.clear()
        row = selected_row(self.req_table)
        cap = row[3] if row else None
        try:
            if cap is not None:
                _, rows = self.p.db.query(
                    "SELECT t.vehicleNo, CONCAT(t.vehicleNo, ' (', t.capacityLiters, ' L · ', "
                    "       u.firstName, ' ', u.lastName, ')') "
                    "FROM Tanker t JOIN Users u ON u.userId = t.driverUserId "
                    "WHERE t.status = 'Available' AND t.capacityLiters = ? ORDER BY t.vehicleNo", (cap,))
            else:
                _, rows = self.p.db.query(
                    "SELECT t.vehicleNo, CONCAT(t.vehicleNo, ' (', t.capacityLiters, ' L · ', "
                    "       u.firstName, ' ', u.lastName, ')') "
                    "FROM Tanker t JOIN Users u ON u.userId = t.driverUserId "
                    "WHERE t.status = 'Available' ORDER BY t.vehicleNo")
        except DBError as e:
            error(self, e)
            return
        for vno, label in rows:
            self.tanker_box.addItem(label, vno)

    def dispatch_tanker(self):
        row = selected_row(self.req_table)
        if not row:
            info(self, "Select a pending tanker request first.")
            return
        vno = self.tanker_box.currentData()
        if not vno:
            info(self, "No available tanker with a driver matches this capacity.")
            return
        try:
            _, (msg,) = self.p.db.call(
                "DECLARE @msg VARCHAR(255); EXEC sp_AssignTanker ?, ?, @msg OUTPUT; SELECT @msg;",
                (row[0], vno), has_out=True)
            info(self, msg)
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def _set_req_status(self, new_status):
        row = selected_row(self.req_table)
        if not row:
            info(self, "Select a tanker request first.")
            return
        if new_status == "Delivered" and row[7] != "Dispatched":
            info(self, "Only Dispatched requests can be marked Delivered.")
            return
        try:
            self.p.db.execute("UPDATE TankerRequest SET status = ? WHERE requestId = ?",
                              (new_status, row[0]))
            info(self, f"Request #{row[0]} marked {new_status}.")
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def _pick_complaint(self):
        row = selected_row(self.cmp_table)
        if row:
            self.cmp_notes.setText(row[6] or "")
            self.cmp_status.setCurrentText("Resolved" if row[5] == "In Progress" else "In Progress")

    def update_complaint(self):
        row = selected_row(self.cmp_table)
        if not row:
            info(self, "Select a complaint first.")
            return
        try:
            self.p.db.execute(
                "UPDATE Complaint SET status = ?, resolutionNotes = ?, assignedEmployeeId = ? "
                "WHERE ticketId = ?",
                (self.cmp_status.currentText(), self.cmp_notes.text().strip() or None,
                 self.p.user["userId"], row[0]))
            info(self, f"Complaint #{row[0]} updated.")
            self.cmp_notes.clear()
            self.refresh()
            self.p.refresh_all(exclude=self)
        except DBError as e:
            error(self, e)

    def view_history(self):
        row = selected_row(self.cmp_table)
        if not row:
            info(self, "Select a complaint first.")
            return
        show_complaint_history(self, self.p.db, row[0])
