-- =====================================================================
-- 06_demo_queries.sql : SQL behind each screen (T-SQL / SSMS)
-- Section B statements are SUPPOSED to fail - they prove triggers &
-- constraints reject invalid data.
-- =====================================================================
USE puums;
GO

-- =========================== A. SCREEN QUERIES ========================

-- [Screen 1] Login (role read from unified Users; PBKDF2 verified in app)
SELECT userId, cnic, email, firstName, lastName, role
FROM Users
WHERE cnic = '42101-1234567-1' OR email = '42101-1234567-1';

-- [Screen 2] Registration: Users + Premise in one transaction
EXEC sp_RegisterCitizen '42101-7777777-7','Ali','Hassan','0333-7777777','ali.h@mail.com',
     'pbkdf2_sha256$puums_demo_salt$706e5c4c1d196293289f17f4f5ef893646e2702efa8d2b75766da2206fd96142',
     '9','Street 1','Malir Cantt',6,'Residential';
SELECT u.cnic, u.firstName, u.role, pa.fullAddress, pa.regionName, pa.cityName
FROM Users u JOIN vw_PremiseAddress pa ON pa.ownerUserId = u.userId
WHERE u.cnic = '42101-7777777-7';

-- [Screen 3] Citizen dashboard: premises + active bills
SELECT pa.fullAddress, pa.premiseType, pa.regionName, COUNT(sc.connectionId) AS activeConnections
FROM vw_PremiseAddress pa
JOIN Users u ON u.userId = pa.ownerUserId
LEFT JOIN ServiceConnection sc ON sc.premiseId = pa.premiseId AND sc.status = 'Active'
WHERE u.cnic = '42101-1234567-1'
GROUP BY pa.premiseId, pa.fullAddress, pa.premiseType, pa.regionName;

SELECT utility, provider, FORMAT(billingMonth,'MMM yyyy') AS month,
       totalAmount, balanceDue, dueDate, status
FROM vw_CitizenActiveBills
WHERE cnic = '42101-1234567-1'
ORDER BY billingMonth DESC, utility;

-- [Screen 14] Bill breakdown
SELECT itemNo, chargeType, chargeDescription, units, unitRate, lineAmount,
       previousReading, currentReading, unitsConsumed
FROM vw_BillLineItems WHERE billId = 10 ORDER BY itemNo;

-- [Screen 16] Transaction ledger (Successful + Failed attempts)
SELECT transactionRef, paymentDate, amountPaid, paymentMethod, allocatedBills, transactionStatus
FROM vw_PaymentLedger WHERE cnic = '42101-1234567-1' ORDER BY paymentDate DESC;

-- [Screen 9] Operational analytics
SELECT * FROM vw_CollectionEfficiency ORDER BY billingMonth, providerName;
SELECT * FROM vw_OutstandingDebt;
SELECT * FROM vw_RegionalConsumption WHERE readingMonth = '2026-09-01';

-- [Screen 6] Employee task queue (Karachi East + KWSC)
SELECT taskRef, taskType, customer, area, status
FROM vw_EmployeeTaskQueue WHERE regionId = 1 AND providerId = 3;
GO

-- ================== B. CONSTRAINT / TRIGGER / ACID DEMOS ==============
-- (Run individually in SSMS: each is expected to raise an error / rollback)

-- trg_validate_meter_reading: reading lower than previous
-- INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId)
-- VALUES ('2026-10-01', CAST(GETDATE() AS DATE), 100, 3, 4);

-- trg_validate_tariff_slab_overlap: overlapping slab range
-- INSERT INTO TariffSlab (tariffId, slabNumber, minUnits, maxUnits, ratePerUnit)
-- VALUES (1, 9, 50, 120, 12.00);

-- trg_prevent_overpayment: allocate more than bill balance
-- INSERT INTO PaymentAllocation (paymentId, billId, allocatedAmount) VALUES (1, 12, 999999);

-- uq_tariff_version: duplicate effective date
-- INSERT INTO Tariff (consumerCategory, fixedCharges, fpaRate, gstPercent, effectiveDate, providerId)
-- VALUES ('Residential', 200, 2, 18, '2026-07-01', 1);

-- CHECK constraint: malformed CNIC
-- INSERT INTO Users (cnic, firstName, lastName, role) VALUES ('123', 'X', 'Y', 'Citizen');

-- ACID rollback demo (simulated network drop -> logged in PaymentAttemptLog)
DECLARE @sana INT = (SELECT userId FROM Users WHERE cnic = '42101-3456789-3');
DECLARE @j NVARCHAR(MAX) = (SELECT billId, occVersion AS ver FROM Bill WHERE billId = 12 FOR JSON PATH);
DECLARE @pid INT, @msg VARCHAR(255);
EXEC sp_ProcessPayment @sana, @j, 500, 'Card', 1, @pid OUTPUT, @msg OUTPUT;
SELECT @pid AS paymentId, @msg AS result;
SELECT * FROM PaymentAttemptLog ORDER BY attemptedAt DESC;
SELECT * FROM ComplaintStatusLog ORDER BY changedAt;
GO
