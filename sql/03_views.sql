-- =====================================================================
-- 03_views.sql : derived values computed in views (T-SQL / SQL Server)
-- =====================================================================
USE puums;
GO

CREATE OR ALTER VIEW vw_PremiseAddress AS
SELECT  p.premiseId,
        p.ownerUserId,
        p.regionId,
        p.premiseType,
        p.houseNo,
        p.street,
        p.area,
        r.regionName,
        c.cityName,
        c.province,
        CONCAT('House ', p.houseNo, ', ', p.street, ', ', p.area) AS fullAddress
FROM Premise p
JOIN Region r ON r.regionId = p.regionId
JOIN City   c ON c.cityId   = r.cityId;
GO

CREATE OR ALTER VIEW vw_MeterReadingUsage AS
SELECT  mr.readingId,
        mr.connectionId,
        mr.recordedByUserId,
        mr.readingMonth,
        mr.readingDate,
        COALESCE(
            LAG(mr.currentReading) OVER (PARTITION BY mr.connectionId ORDER BY mr.readingMonth),
            0
        ) AS previousReading,
        mr.currentReading,
        mr.currentReading - COALESCE(
            LAG(mr.currentReading) OVER (PARTITION BY mr.connectionId ORDER BY mr.readingMonth),
            0
        ) AS unitsConsumed
FROM MeterReading mr;
GO

CREATE OR ALTER VIEW vw_BillBalance AS
SELECT  b.billId,
        b.connectionId,
        b.billingMonth,
        b.issueDate,
        b.dueDate,
        b.occVersion,
        COALESCE(li.totalAmount, 0)                                     AS totalAmount,
        COALESCE(pa.paidAmount, 0)                                      AS paidAmount,
        COALESCE(li.totalAmount, 0) - COALESCE(pa.paidAmount, 0)        AS balanceDue,
        CASE
            WHEN COALESCE(pa.paidAmount, 0) >= COALESCE(li.totalAmount, 0) THEN 'Paid'
            WHEN COALESCE(pa.paidAmount, 0) > 0 THEN 'Partially Paid'
            WHEN b.dueDate < CAST(GETDATE() AS DATE) THEN 'Overdue'
            ELSE 'Unpaid'
        END                                                             AS status
FROM Bill b
LEFT JOIN (SELECT billId, SUM(ROUND(units * unitRate, 2)) AS totalAmount
             FROM BillLineItem GROUP BY billId) li ON li.billId = b.billId
LEFT JOIN (SELECT billId, SUM(allocatedAmount) AS paidAmount
             FROM PaymentAllocation GROUP BY billId) pa ON pa.billId = b.billId;
GO

CREATE OR ALTER VIEW vw_CitizenActiveBills AS
SELECT  u.userId,
        u.cnic,
        bb.billId,
        pr.utilityType  AS utility,
        pr.providerName AS provider,
        sc.consumerNo,
        bb.billingMonth,
        bb.totalAmount,
        bb.balanceDue,
        bb.dueDate,
        bb.status,
        bb.occVersion
FROM vw_BillBalance bb
JOIN ServiceConnection sc ON sc.connectionId = bb.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Users u              ON u.userId        = p.ownerUserId
JOIN Provider pr          ON pr.providerId   = sc.providerId
WHERE sc.status = 'Active';
GO

CREATE OR ALTER VIEW vw_BillLineItems AS
SELECT  b.billId,
        pr.providerName,
        pr.utilityType,
        sc.consumerNo,
        sc.meterNo,
        b.billingMonth,
        b.dueDate,
        bb.status,
        mru.previousReading,
        mru.currentReading,
        mru.unitsConsumed,
        li.itemNo,
        li.chargeType,
        li.chargeDescription,
        li.units,
        li.unitRate,
        ROUND(li.units * li.unitRate, 2) AS lineAmount
FROM Bill b
JOIN vw_BillBalance bb         ON bb.billId        = b.billId
JOIN ServiceConnection sc      ON sc.connectionId  = b.connectionId
JOIN Provider pr               ON pr.providerId    = sc.providerId
JOIN BillLineItem li           ON li.billId        = b.billId
LEFT JOIN vw_MeterReadingUsage mru
                               ON mru.connectionId = b.connectionId
                              AND mru.readingMonth = b.billingMonth;
GO

CREATE OR ALTER VIEW vw_PaymentLedger AS
SELECT  pay.paymentId,
        'TXN-' + RIGHT('00000' + CAST(pay.paymentId AS VARCHAR(10)), 5) AS transactionRef,
        u.userId,
        u.cnic,
        pay.paymentDate,
        SUM(pa.allocatedAmount)                                         AS amountPaid,
        pay.paymentMethod,
        'Successful'                                                    AS transactionStatus,
        STRING_AGG(
            CAST(pr.utilityType + ' ' + FORMAT(b.billingMonth, 'MMM yyyy')
                 + ' (Rs. ' + CAST(pa.allocatedAmount AS VARCHAR(20)) + ')' AS NVARCHAR(MAX)),
            '; '
        ) WITHIN GROUP (ORDER BY b.dueDate)                             AS allocatedBills
FROM Payment pay
JOIN PaymentAllocation pa ON pa.paymentId    = pay.paymentId
JOIN Bill b               ON b.billId        = pa.billId
JOIN ServiceConnection sc ON sc.connectionId = b.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Users u              ON u.userId        = p.ownerUserId
JOIN Provider pr          ON pr.providerId   = sc.providerId
GROUP BY pay.paymentId, u.userId, u.cnic, pay.paymentDate, pay.paymentMethod
UNION ALL
SELECT  CAST(NULL AS INT)                                               AS paymentId,
        'FAIL-' + RIGHT('00000' + CAST(pal.attemptId AS VARCHAR(10)), 5) AS transactionRef,
        u.userId,
        u.cnic,
        pal.attemptedAt                                                 AS paymentDate,
        pal.attemptedAmount                                             AS amountPaid,
        pal.paymentMethod,
        'Failed'                                                        AS transactionStatus,
        CAST(pal.errorReason AS NVARCHAR(MAX))                          AS allocatedBills
FROM PaymentAttemptLog pal
JOIN Users u ON u.userId = pal.userId;
GO

CREATE OR ALTER VIEW vw_OutstandingDebt AS
SELECT  pr.providerName,
        r.regionName,
        COUNT(*)           AS unpaidBills,
        SUM(bb.balanceDue) AS amountOutstanding,
        MIN(bb.dueDate)    AS oldestDueDate
FROM vw_BillBalance bb
JOIN ServiceConnection sc ON sc.connectionId = bb.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Region r             ON r.regionId      = p.regionId
JOIN Provider pr          ON pr.providerId   = sc.providerId
WHERE bb.balanceDue > 0
GROUP BY pr.providerName, r.regionName;
GO

CREATE OR ALTER VIEW vw_CollectionEfficiency AS
SELECT  bb.billingMonth,
        pr.providerName,
        SUM(bb.totalAmount)                                                 AS amountBilled,
        SUM(bb.paidAmount)                                                  AS amountCollected,
        ROUND(100.0 * SUM(bb.paidAmount) / NULLIF(SUM(bb.totalAmount), 0), 1) AS efficiencyPct
FROM vw_BillBalance bb
JOIN ServiceConnection sc ON sc.connectionId = bb.connectionId
JOIN Provider pr          ON pr.providerId   = sc.providerId
GROUP BY bb.billingMonth, pr.providerName;
GO

CREATE OR ALTER VIEW vw_RegionalConsumption AS
SELECT  mru.readingMonth,
        r.regionName,
        SUM(CASE WHEN pr.utilityType = 'Electricity' THEN mru.unitsConsumed ELSE 0 END) AS electricityUnits,
        SUM(CASE WHEN pr.utilityType = 'Gas'         THEN mru.unitsConsumed ELSE 0 END) AS gasUnits,
        SUM(CASE WHEN pr.utilityType = 'Piped Water' THEN mru.unitsConsumed ELSE 0 END) AS waterUnits
FROM vw_MeterReadingUsage mru
JOIN ServiceConnection sc ON sc.connectionId = mru.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Region r             ON r.regionId      = p.regionId
JOIN Provider pr          ON pr.providerId   = sc.providerId
GROUP BY mru.readingMonth, r.regionName;
GO

CREATE OR ALTER VIEW vw_EmployeeTaskQueue AS
SELECT  'CMP-' + CAST(c.ticketId AS VARCHAR(10)) AS taskRef,
        'Complaint'                              AS taskType,
        CONCAT(u.firstName, ' ', u.lastName)     AS customer,
        CAST(p.area AS VARCHAR(160))             AS area,
        c.status,
        p.regionId,
        sc.providerId,
        c.filingDate                             AS taskDate
FROM Complaint c
JOIN ServiceConnection sc ON sc.connectionId = c.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Users u              ON u.userId        = p.ownerUserId
WHERE c.status <> 'Resolved'
UNION ALL
SELECT  'T-' + CAST(tr.requestId AS VARCHAR(10)) AS taskRef,
        'Water Tanker'                           AS taskType,
        CONCAT(u.firstName, ' ', u.lastName)     AS customer,
        CAST(pa.fullAddress AS VARCHAR(160))     AS area,
        tr.status,
        pa.regionId,
        r.providerId,
        CAST(tr.deliveryDate AS DATETIME2)       AS taskDate
FROM TankerRequest tr
JOIN vw_PremiseAddress pa ON pa.premiseId    = tr.premiseId
JOIN Users u              ON u.userId        = pa.ownerUserId
JOIN TankerRate r         ON r.tankerRateId  = tr.tankerRateId
WHERE tr.status IN ('Pending','Dispatched');
GO
