-- =====================================================================
-- 02_triggers.sql : integrity & audit triggers (T-SQL / SQL Server)
-- =====================================================================
USE puums;
GO

-- 1. Reject an allocation larger than what is still owed on the bill
CREATE OR ALTER TRIGGER trg_prevent_overpayment
ON PaymentAllocation
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1
        FROM (SELECT DISTINCT billId FROM inserted) b
        OUTER APPLY (
            SELECT COALESCE(SUM(ROUND(units * unitRate, 2)), 0) AS totalAmt
            FROM BillLineItem WHERE billId = b.billId
        ) li
        OUTER APPLY (
            SELECT COALESCE(SUM(allocatedAmount), 0) AS paidAmt
            FROM PaymentAllocation WHERE billId = b.billId
        ) pa
        WHERE pa.paidAmt > li.totalAmt
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50001, 'Overpayment: allocation exceeds remaining bill balance', 1;
    END
END;
GO

-- 2. Meter reading monotonic check against prior/next month
CREATE OR ALTER TRIGGER trg_validate_meter_reading
ON MeterReading
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- Normalize readingMonth to 1st of month if needed
    IF EXISTS (SELECT 1 FROM inserted WHERE DAY(readingMonth) <> 1)
    BEGIN
        UPDATE mr
           SET readingMonth = DATEFROMPARTS(YEAR(mr.readingMonth), MONTH(mr.readingMonth), 1)
          FROM MeterReading mr
          JOIN inserted i ON i.readingId = mr.readingId
         WHERE DAY(mr.readingMonth) <> 1;
    END

    IF EXISTS (
        SELECT 1
        FROM inserted i
        OUTER APPLY (
            SELECT TOP 1 m.currentReading AS prevVal
            FROM MeterReading m
            WHERE m.connectionId = i.connectionId
              AND m.readingMonth < DATEFROMPARTS(YEAR(i.readingMonth), MONTH(i.readingMonth), 1)
              AND m.readingId <> i.readingId
            ORDER BY m.readingMonth DESC
        ) p
        OUTER APPLY (
            SELECT TOP 1 m.currentReading AS nextVal
            FROM MeterReading m
            WHERE m.connectionId = i.connectionId
              AND m.readingMonth > DATEFROMPARTS(YEAR(i.readingMonth), MONTH(i.readingMonth), 1)
              AND m.readingId <> i.readingId
            ORDER BY m.readingMonth ASC
        ) n
        WHERE (p.prevVal IS NOT NULL AND i.currentReading < p.prevVal)
           OR (n.nextVal IS NOT NULL AND i.currentReading > n.nextVal)
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50002, 'Current reading cannot be below previous reading or above a later month reading', 1;
    END
END;
GO

-- 3. Reject overlapping unit ranges within the same Tariff
CREATE OR ALTER TRIGGER trg_validate_tariff_slab_overlap
ON TariffSlab
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN TariffSlab s
          ON s.tariffId = i.tariffId
         AND s.slabNumber <> i.slabNumber
         AND i.minUnits <= ISNULL(s.maxUnits, 2147483647)
         AND ISNULL(i.maxUnits, 2147483647) >= s.minUnits
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50003, 'Overlapping tariff slab unit range', 1;
    END
END;
GO

-- 4. Keep tanker availability in sync with request status
CREATE OR ALTER TRIGGER trg_tanker_status_sync
ON TankerRequest
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE t
       SET status = CASE
                        WHEN i.status = 'Dispatched' THEN 'Busy'
                        WHEN i.status IN ('Delivered', 'Cancelled') THEN 'Available'
                        ELSE t.status
                    END
      FROM Tanker t
      JOIN inserted i ON i.vehicleNo = t.vehicleNo
      JOIN deleted  d ON d.requestId = i.requestId
     WHERE i.vehicleNo IS NOT NULL
       AND i.status <> d.status;
END;
GO

-- 5. Audit every complaint status change
CREATE OR ALTER TRIGGER trg_complaint_status_log
ON Complaint
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO ComplaintStatusLog (ticketId, oldStatus, newStatus)
    SELECT i.ticketId, d.status, i.status
      FROM inserted i
      JOIN deleted  d ON d.ticketId = i.ticketId
     WHERE i.status <> d.status;
END;
GO
