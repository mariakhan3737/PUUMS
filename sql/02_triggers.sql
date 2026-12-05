-- =====================================================================
-- 02_triggers.sql : integrity & audit triggers (3NF schema)
-- =====================================================================
USE puums;

DROP TRIGGER IF EXISTS trg_prevent_overpayment;
DROP TRIGGER IF EXISTS trg_validate_meter_reading;
DROP TRIGGER IF EXISTS trg_validate_meter_reading_upd;
DROP TRIGGER IF EXISTS trg_validate_tariff_slab_overlap;
DROP TRIGGER IF EXISTS trg_validate_tariff_slab_overlap_upd;
DROP TRIGGER IF EXISTS trg_tanker_status_sync;
DROP TRIGGER IF EXISTS trg_complaint_status_log;

DELIMITER $$

-- 1. Reject an allocation larger than what is still owed on the bill
CREATE TRIGGER trg_prevent_overpayment
BEFORE INSERT ON PaymentAllocation
FOR EACH ROW
BEGIN
    DECLARE v_total DECIMAL(12,2);
    DECLARE v_paid  DECIMAL(12,2);

    SELECT COALESCE(SUM(ROUND(units * unitRate, 2)), 0)
      INTO v_total
      FROM BillLineItem WHERE billId = NEW.billId;

    SELECT COALESCE(SUM(allocatedAmount), 0)
      INTO v_paid
      FROM PaymentAllocation WHERE billId = NEW.billId;

    IF NEW.allocatedAmount > v_total - v_paid THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Overpayment: allocation exceeds remaining bill balance';
    END IF;
END$$

-- 2. Meter reading monotonic check against prior/next month (INSERT)
CREATE TRIGGER trg_validate_meter_reading
BEFORE INSERT ON MeterReading
FOR EACH ROW
BEGIN
    DECLARE v_prev DECIMAL(12,2);
    DECLARE v_next DECIMAL(12,2);

    SET NEW.readingMonth = DATE_FORMAT(NEW.readingMonth, '%Y-%m-01');

    SET v_prev = (SELECT currentReading FROM MeterReading
                   WHERE connectionId = NEW.connectionId
                     AND readingMonth < NEW.readingMonth
                   ORDER BY readingMonth DESC LIMIT 1);
    IF v_prev IS NOT NULL AND NEW.currentReading < v_prev THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Current reading cannot be below previous reading';
    END IF;

    SET v_next = (SELECT currentReading FROM MeterReading
                   WHERE connectionId = NEW.connectionId
                     AND readingMonth > NEW.readingMonth
                   ORDER BY readingMonth ASC LIMIT 1);
    IF v_next IS NOT NULL AND NEW.currentReading > v_next THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Current reading cannot exceed a later month reading';
    END IF;
END$$

-- 2b. Meter reading monotonic check (UPDATE)
CREATE TRIGGER trg_validate_meter_reading_upd
BEFORE UPDATE ON MeterReading
FOR EACH ROW
BEGIN
    DECLARE v_prev DECIMAL(12,2);
    DECLARE v_next DECIMAL(12,2);

    SET NEW.readingMonth = DATE_FORMAT(NEW.readingMonth, '%Y-%m-01');

    SET v_prev = (SELECT currentReading FROM MeterReading
                   WHERE connectionId = NEW.connectionId
                     AND readingMonth < NEW.readingMonth
                     AND readingId <> NEW.readingId
                   ORDER BY readingMonth DESC LIMIT 1);
    IF v_prev IS NOT NULL AND NEW.currentReading < v_prev THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Current reading cannot be below previous reading';
    END IF;

    SET v_next = (SELECT currentReading FROM MeterReading
                   WHERE connectionId = NEW.connectionId
                     AND readingMonth > NEW.readingMonth
                     AND readingId <> NEW.readingId
                   ORDER BY readingMonth ASC LIMIT 1);
    IF v_next IS NOT NULL AND NEW.currentReading > v_next THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Current reading cannot exceed a later month reading';
    END IF;
END$$

-- 3. Reject overlapping unit ranges within the same Tariff
CREATE TRIGGER trg_validate_tariff_slab_overlap
BEFORE INSERT ON TariffSlab
FOR EACH ROW
BEGIN
    IF EXISTS (
        SELECT 1 FROM TariffSlab
         WHERE tariffId = NEW.tariffId
           AND NEW.minUnits <= COALESCE(maxUnits, 2147483647)
           AND COALESCE(NEW.maxUnits, 2147483647) >= minUnits
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Overlapping tariff slab unit range';
    END IF;
END$$

CREATE TRIGGER trg_validate_tariff_slab_overlap_upd
BEFORE UPDATE ON TariffSlab
FOR EACH ROW
BEGIN
    IF EXISTS (
        SELECT 1 FROM TariffSlab
         WHERE tariffId = NEW.tariffId
           AND slabNumber <> NEW.slabNumber
           AND NEW.minUnits <= COALESCE(maxUnits, 2147483647)
           AND COALESCE(NEW.maxUnits, 2147483647) >= minUnits
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Overlapping tariff slab unit range';
    END IF;
END$$

-- 4. Keep tanker availability in sync with request status
CREATE TRIGGER trg_tanker_status_sync
AFTER UPDATE ON TankerRequest
FOR EACH ROW
BEGIN
    IF NEW.vehicleNo IS NOT NULL AND NEW.status <> OLD.status THEN
        IF NEW.status = 'Dispatched' THEN
            UPDATE Tanker SET status = 'Busy' WHERE vehicleNo = NEW.vehicleNo;
        ELSEIF NEW.status IN ('Delivered','Cancelled') THEN
            UPDATE Tanker SET status = 'Available' WHERE vehicleNo = NEW.vehicleNo;
        END IF;
    END IF;
END$$

-- 5. Audit every complaint status change
CREATE TRIGGER trg_complaint_status_log
AFTER UPDATE ON Complaint
FOR EACH ROW
BEGIN
    IF NEW.status <> OLD.status THEN
        INSERT INTO ComplaintStatusLog (ticketId, oldStatus, newStatus)
        VALUES (NEW.ticketId, OLD.status, NEW.status);
    END IF;
END$$

DELIMITER ;
