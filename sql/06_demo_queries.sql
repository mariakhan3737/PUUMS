-- =====================================================================
-- 06_demo_queries.sql : the SQL behind each implemented screen (3NF)
-- Section B statements are SUPPOSED to fail - they show triggers and
-- constraints rejecting bad data.
-- =====================================================================
USE puums;

-- =========================== A. SCREEN QUERIES ========================

-- [Screen 1] Login: role is read from unified Users table (password verified via PBKDF2 in app)
SELECT userId, cnic, email, firstName, lastName, role
FROM Users
WHERE cnic = '42101-1234567-1' OR email = '42101-1234567-1';

-- [Screen 2] Registration: Users + Premise in one transaction
CALL sp_RegisterCitizen('42101-7777777-7','Ali','Hassan','0333-7777777','ali.h@mail.com',
                        'pbkdf2_sha256$puums_demo_salt$706e5c4c1d196293289f17f4f5ef893646e2702efa8d2b75766da2206fd96142',
                        '9','Street 1','Malir Cantt',6,'Residential');
SELECT u.cnic, u.firstName, u.role, pa.fullAddress, pa.regionName, pa.cityName
FROM Users u
JOIN vw_PremiseAddress pa ON pa.ownerUserId = u.userId
WHERE u.cnic = '42101-7777777-7';

-- [Screen 3] Citizen dashboard: premises + active-connection bills
SELECT pa.fullAddress, pa.premiseType, pa.regionName,
       COUNT(sc.connectionId) AS activeConnections
FROM vw_PremiseAddress pa
JOIN Users u ON u.userId = pa.ownerUserId
LEFT JOIN ServiceConnection sc ON sc.premiseId = pa.premiseId AND sc.status = 'Active'
WHERE u.cnic = '42101-1234567-1'
GROUP BY pa.premiseId, pa.fullAddress, pa.premiseType, pa.regionName;

SELECT utility, provider, DATE_FORMAT(billingMonth,'%b %Y') AS month,
       totalAmount, balanceDue, dueDate, status
FROM vw_CitizenActiveBills
WHERE cnic = '42101-1234567-1'
ORDER BY billingMonth DESC, utility;

-- [Screen 14] Bill breakdown
SELECT itemNo, chargeType, chargeDescription, units, unitRate, lineAmount,
       previousReading, currentReading, unitsConsumed
FROM vw_BillLineItems
WHERE billId = 10
ORDER BY itemNo;

-- [Screen 13] My utility connections
SELECT pr.providerName, pr.utilityType, sc.consumerNo, sc.meterNo,
       p.area AS premise, sc.status, sc.connectionDate
FROM ServiceConnection sc
JOIN Premise p   ON p.premiseId   = sc.premiseId
JOIN Users u     ON u.userId      = p.ownerUserId
JOIN Provider pr ON pr.providerId = sc.providerId
WHERE u.cnic = '42101-1234567-1';

-- [Screen 4] TRANSACTION SCREEN: pay electricity + gas (Sep) in one go
SET @maria_id = (SELECT userId FROM Users WHERE cnic = '42101-1234567-1');
SELECT billId, utility, balanceDue, occVersion
FROM vw_CitizenActiveBills
WHERE userId = @maria_id AND balanceDue > 0;

CALL sp_ProcessPayment(@maria_id,
     (SELECT JSON_ARRAYAGG(JSON_OBJECT('billId', billId, 'ver', occVersion))
        FROM Bill WHERE billId IN (10, 14)),
     (SELECT SUM(balanceDue) FROM vw_BillBalance WHERE billId IN (10, 14)),
     'Card', FALSE, @pid, @msg);
SELECT @pid AS paymentId, @msg AS result;

-- [Screen 16] Transaction ledger (includes both Successful and Failed attempts)
SELECT transactionRef, paymentDate, amountPaid, paymentMethod,
       allocatedBills, transactionStatus
FROM vw_PaymentLedger
WHERE userId = @maria_id
ORDER BY paymentDate DESC;

-- [Screen 7] Meter reading entry
SELECT sc.connectionId, sc.consumerNo, sc.meterNo, pr.providerName,
       CONCAT(u.firstName,' ',u.lastName) AS customer,
       (SELECT currentReading FROM MeterReading m
         WHERE m.connectionId = sc.connectionId
         ORDER BY readingMonth DESC LIMIT 1) AS lastReading
FROM ServiceConnection sc
JOIN Provider pr ON pr.providerId = sc.providerId
JOIN Premise p   ON p.premiseId   = sc.premiseId
JOIN Users u     ON u.userId      = p.ownerUserId
WHERE sc.consumerNo = 'SG-7788-2210' OR sc.meterNo = 'SG-7788-2210';

INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId)
VALUES ('2026-10-01', CURDATE(), 3335, 2, 3);
SELECT readingMonth, previousReading, currentReading, unitsConsumed
FROM vw_MeterReadingUsage WHERE connectionId = 2 ORDER BY readingMonth;

-- [Screen 10] Tariff management
SELECT pr.providerName, t.consumerCategory, s.slabNumber, s.minUnits, s.maxUnits,
       s.ratePerUnit, t.fixedCharges, t.fpaRate, t.gstPercent, t.effectiveDate
FROM Tariff t
JOIN TariffSlab s ON s.tariffId = t.tariffId
JOIN Provider pr  ON pr.providerId = t.providerId
ORDER BY pr.providerName, t.consumerCategory, t.effectiveDate, s.slabNumber;

CALL sp_CalculateCascadingTariff(1, 'Residential', '2026-09-01', 150, @t, @chg);
SELECT @t AS tariffUsed, @chg AS slabCharge;
CALL sp_CalculateCascadingTariff(1, 'Residential', '2026-10-01', 150, @t, @chg);
SELECT @t AS tariffUsed, @chg AS slabCharge;

-- [Screen 11] Providers and regions (normalized City -> Region)
SELECT providerId, providerName, utilityType, contactPhone, department FROM Provider;
SELECT r.regionId, r.regionName, c.cityName, c.province
FROM Region r JOIN City c ON c.cityId = r.cityId;

-- [Screen 18] Monthly billing cycle for October (K-Electric only)
CALL sp_GenerateMonthlyBills('2026-10-01', 1, 1, @g, @s, @f);
SELECT @g AS billsGenerated, @s AS billsSkipped, @f AS billsFailed;
SELECT br.billingMonth, br.providerId, br.billsGenerated, br.billsSkipped,
       br.billsFailed, u.email AS runBy, br.runAt
FROM BillingRun br JOIN Users u ON u.userId = br.runByUserId
ORDER BY br.runAt DESC;

-- [Screen 9] Analytics
SELECT * FROM vw_CollectionEfficiency ORDER BY billingMonth, providerName;
SELECT * FROM vw_OutstandingDebt;
SELECT * FROM vw_RegionalConsumption WHERE readingMonth = '2026-09-01';

-- [Screen 6] Employee task queue for Karachi East + KWSC
SELECT taskRef, taskType, customer, area, status
FROM vw_EmployeeTaskQueue
WHERE regionId = 1 AND providerId = 3;

-- ================== B. CONSTRAINT / TRIGGER / ACID DEMOS ==============
-- (each of these is expected to raise an error or roll back)

-- trg_validate_meter_reading: reading lower than previous
INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId)
VALUES ('2026-10-01', CURDATE(), 100, 3, 4);

-- uq_one_reading_per_month: second reading for the same month
INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId)
VALUES ('2026-09-01', CURDATE(), 99999, 1, 2);

-- trg_prevent_overpayment: allocate more than the bill's balance
INSERT INTO PaymentAllocation (paymentId, billId, allocatedAmount) VALUES (1, 12, 999999);

-- uq_tariff_version: duplicate effective date
INSERT INTO Tariff (consumerCategory, fixedCharges, fpaRate, gstPercent, effectiveDate, providerId)
VALUES ('Residential', 200, 2, 18, '2026-07-01', 1);

-- trg_validate_tariff_slab_overlap: overlapping slab range
INSERT INTO TariffSlab (tariffId, slabNumber, minUnits, maxUnits, ratePerUnit)
VALUES (1, 9, 50, 120, 12.00);

-- CHECK constraint: malformed CNIC
INSERT INTO Users (cnic, firstName, lastName, role) VALUES ('123', 'X', 'Y', 'Citizen');

-- ACID: amount above outstanding -> ROLLBACK, logged in PaymentAttemptLog
SET @sana_id = (SELECT userId FROM Users WHERE cnic = '42101-3456789-3');
CALL sp_ProcessPayment(@sana_id,
     (SELECT JSON_ARRAYAGG(JSON_OBJECT('billId', billId, 'ver', occVersion)) FROM Bill WHERE billId = 12),
     999999, 'Card', FALSE, @pid, @msg);
SELECT @pid, @msg;

-- ACID: stale OCC version
CALL sp_ProcessPayment(@maria_id, '[{"billId": 1, "ver": 0}]', 100, 'Card', FALSE, @pid, @msg);
SELECT @pid, @msg;

-- ACID: simulated network drop -> nothing persists, attempt logged
SELECT billId, balanceDue, status FROM vw_BillBalance WHERE billId = 12;
CALL sp_ProcessPayment(@sana_id,
     (SELECT JSON_ARRAYAGG(JSON_OBJECT('billId', billId, 'ver', occVersion)) FROM Bill WHERE billId = 12),
     500, 'Card', TRUE, @pid, @msg);
SELECT @pid, @msg;
SELECT billId, balanceDue, status FROM vw_BillBalance WHERE billId = 12;

-- Audit trails
SELECT * FROM PaymentAttemptLog ORDER BY attemptedAt DESC;
SELECT * FROM ComplaintStatusLog ORDER BY changedAt;
