-- =====================================================================
-- 05_seed.sql : pilot-region (Karachi) demo data (3NF schema)
-- Demo passwords (PBKDF2-SHA256): pass123  |  Super-Admin: admin@puums.pk / admin123
-- =====================================================================
USE puums;

SET @PW_ADMIN = 'pbkdf2_sha256$puums_admin_salt$789748163b5b75de088195907350341e432d0c69f70499ca31aba6cc0f888d40';
SET @PW_DEMO  = 'pbkdf2_sha256$puums_demo_salt$706e5c4c1d196293289f17f4f5ef893646e2702efa8d2b75766da2206fd96142';

-- Cities & Regions (Setup Screen 2)
INSERT INTO City (cityName, province) VALUES ('Karachi', 'Sindh');
INSERT INTO Region (regionName, cityId) VALUES
 ('Karachi East', 1), ('Karachi West', 1), ('Karachi South', 1),
 ('Karachi Central', 1), ('Korangi', 1), ('Malir', 1), ('Keamari', 1);

-- Providers (Setup Screen 2)
INSERT INTO Provider (providerName, utilityType, contactPhone, department) VALUES
 ('K-Electric','Electricity','021-9901-2345','Electricity Dept'),
 ('SSGC','Gas','021-9902-3456','Gas Dept'),
 ('KWSC','Piped Water','021-9903-4567','Water Dept');

-- Super-Admin (userId = 1)
CALL sp_ProvisionEmployee('System','Admin','0300-0000000','admin@puums.pk','Admin',NULL,NULL,@PW_ADMIN,'Super-Admin',@admin_id);

-- Employees with logins (userId = 2, 3, 4)
CALL sp_ProvisionEmployee('Fatima','Noor','0303-1122334','fatima.noor@puums.pk','Meter Reader',1,1,@PW_DEMO,'Employee',@emp_ke);
CALL sp_ProvisionEmployee('Usman','Tariq','0304-5566778','usman.tariq@puums.pk','Meter Reader',2,1,@PW_DEMO,'Employee',@emp_ssgc);
CALL sp_ProvisionEmployee('Ahmad','Khan','0301-2345678','ahmad.khan@puums.pk','Dispatcher',3,1,@PW_DEMO,'Employee',@emp_kwsc);

-- Drivers without portal login (userId = 5, 6, 7)
CALL sp_ProvisionEmployee('Imran','Sheikh','0302-8765432',NULL,'Driver',3,1,NULL,'Employee',@drv1);
CALL sp_ProvisionEmployee('Rashid','Mehmood','0305-1239876',NULL,'Driver',3,1,NULL,'Employee',@drv2);
CALL sp_ProvisionEmployee('Kashif','Ali','0306-4561237',NULL,'Driver',3,4,NULL,'Employee',@drv3);

-- Citizens self-register (Screen 2) -> Users + primary Premise (premiseId 1..4)
CALL sp_RegisterCitizen('42101-1234567-1','Maria','Khan','0321-1111111','maria.khan@mail.com',@PW_DEMO,'12','Street 5','Gulshan-e-Iqbal',1,'Residential');
CALL sp_RegisterCitizen('42101-2345678-2','Bilal','Ahmed','0322-2222222','bilal.ahmed@mail.com',@PW_DEMO,'B-44','Block 13','Federal B Area',4,'Residential');
CALL sp_RegisterCitizen('42101-3456789-3','Sana','Raza','0323-3333333','sana.raza@mail.com',@PW_DEMO,'7','Street 2','Gulshan-e-Iqbal',1,'Residential');
CALL sp_RegisterCitizen('42301-4567890-4','Hamza','Siddiqui','0324-4444444','hamza.s@mail.com',@PW_DEMO,'Shop 3','Zaibunnisa St','Saddar',3,'Commercial');

-- Service connections (Screen 13)
INSERT INTO ServiceConnection (consumerNo, meterNo, connectionDate, status, premiseId, providerId) VALUES
 ('KE-0412345','KE68689','2024-03-01','Active',1,1),
 ('SG-7788-2210','GM-204518','2024-03-01','Active',1,2),
 ('KW-55-0912','WM-33021','2024-03-01','Active',1,3),
 ('KE-0533001','KE70112','2023-06-15','Active',2,1),
 ('SG-7788-3301','GM-205990','2023-06-15','Active',2,2),
 ('KE-0611872','KE71555','2025-01-10','Active',3,1),
 ('KW-55-1408','WM-34110','2025-01-10','Active',3,3),
 ('KE-0900456','KE80001','2022-09-01','Active',4,1),
 ('SG-9900-0456','GM-300045','2022-09-01','Active',4,2);

-- Tariffs (Setup Screen 1)
INSERT INTO Tariff (consumerCategory, fixedCharges, fpaRate, gstPercent, effectiveDate, providerId) VALUES
 ('Residential', 200, 2.00, 18, '2026-07-01', 1),
 ('Commercial', 1000, 2.00, 18, '2026-07-01', 1),
 ('Residential', 150, 0.00, 17, '2026-07-01', 2),
 ('Commercial',  500, 0.00, 17, '2026-07-01', 2),
 ('Residential', 300, 0.00,  0, '2026-07-01', 3),
 ('Commercial',  800, 0.00,  0, '2026-07-01', 3),
 ('Residential', 200, 2.50, 18, '2026-10-01', 1);

INSERT INTO TariffSlab (tariffId, slabNumber, minUnits, maxUnits, ratePerUnit) VALUES
 (1,1,0,100,10.00),(1,2,101,150,15.00),(1,3,151,300,22.00),(1,4,301,NULL,30.00),
 (2,1,0,500,28.00),(2,2,501,NULL,35.00),
 (3,1,0,100,12.00),(3,2,101,200,20.00),(3,3,201,NULL,35.00),
 (4,1,0,NULL,40.00),
 (5,1,0,20,25.00),(5,2,21,40,35.00),(5,3,41,NULL,50.00),
 (6,1,0,NULL,60.00),
 (7,1,0,100,11.00),(7,2,101,150,16.50),(7,3,151,300,24.00),(7,4,301,NULL,32.00);

-- Meter readings (July = baseline; Aug & Sep billed; Oct KE only for live demo)
INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId) VALUES
 ('2026-07-01','2026-07-28',12040,1,@emp_ke),('2026-07-01','2026-07-28',3100,2,@emp_ssgc),('2026-07-01','2026-07-28',880,3,@emp_kwsc),
 ('2026-07-01','2026-07-28',20500,4,@emp_ke),('2026-07-01','2026-07-28',5400,5,@emp_ssgc),('2026-07-01','2026-07-28',9800,6,@emp_ke),
 ('2026-07-01','2026-07-28',410,7,@emp_kwsc),('2026-07-01','2026-07-28',51000,8,@emp_ke),('2026-07-01','2026-07-28',7700,9,@emp_ssgc);
INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId) VALUES
 ('2026-08-01','2026-08-28',12210,1,@emp_ke),('2026-08-01','2026-08-28',3185,2,@emp_ssgc),('2026-08-01','2026-08-28',912,3,@emp_kwsc),
 ('2026-08-01','2026-08-28',20820,4,@emp_ke),('2026-08-01','2026-08-28',5530,5,@emp_ssgc),('2026-08-01','2026-08-28',9915,6,@emp_ke),
 ('2026-08-01','2026-08-28',438,7,@emp_kwsc),('2026-08-01','2026-08-28',51720,8,@emp_ke),('2026-08-01','2026-08-28',7960,9,@emp_ssgc);
INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId) VALUES
 ('2026-09-01','2026-09-28',12360,1,@emp_ke),('2026-09-01','2026-09-28',3262,2,@emp_ssgc),('2026-09-01','2026-09-28',940,3,@emp_kwsc),
 ('2026-09-01','2026-09-28',21090,4,@emp_ke),('2026-09-01','2026-09-28',5640,5,@emp_ssgc),('2026-09-01','2026-09-28',10040,6,@emp_ke),
 ('2026-09-01','2026-09-28',461,7,@emp_kwsc),('2026-09-01','2026-09-28',52380,8,@emp_ke),('2026-09-01','2026-09-28',8190,9,@emp_ssgc);
INSERT INTO MeterReading (readingMonth, readingDate, currentReading, connectionId, recordedByUserId) VALUES
 ('2026-10-01','2026-10-28',12490,1,@emp_ke),('2026-10-01','2026-10-28',21300,4,@emp_ke),
 ('2026-10-01','2026-10-28',10160,6,@emp_ke),('2026-10-01','2026-10-28',53010,8,@emp_ke);

-- Tanker pricing (KWSC = providerId 3) and fleet
INSERT INTO TankerRate (providerId, capacityLiters, baseFlatRate, urgencySurcharge, effectiveDate) VALUES
 (3,1000,1500,300,'2026-10-01'),
 (3,2000,2500,500,'2026-10-01'),
 (3,5000,5500,1000,'2026-10-01');
INSERT INTO Tanker (vehicleNo, capacityLiters, status, lastMaintenanceDate, driverUserId) VALUES
 ('TK-201',5000,'Available','2026-09-15',@drv1),
 ('TK-188',2000,'Available','2026-08-20',@drv2),
 ('TK-210',2000,'Available','2026-09-30',@drv3),
 ('TK-175',1000,'Maintenance','2026-11-01',NULL);

-- Tanker requests (tankerRateId 1=1000L, 2=2000L, 3=5000L)
INSERT INTO TankerRequest (deliveryDate, urgency, status, premiseId, tankerRateId, vehicleNo) VALUES
 ('2026-10-02','Standard','Delivered',1,2,'TK-188'),
 ('2026-11-12','Standard','Pending',  1,3,NULL),
 ('2026-11-10','Urgent',  'Pending',  2,2,NULL);
CALL sp_AssignTanker(3, 'TK-188', @msg);

-- Complaints (linked to ServiceConnection)
INSERT INTO Complaint (category, filingDate, description, status, connectionId) VALUES
 ('Outage', '2026-09-28 10:15:00','No electricity since morning in our lane.','Open',1),
 ('Leakage','2026-10-15 09:40:00','Water leakage near main valve.','Open',3),
 ('Outage', '2026-11-02 18:05:00','Frequent tripping in the evening.','Open',6);
UPDATE Complaint SET status='In Progress', assignedEmployeeId=@emp_ke WHERE ticketId=1;
UPDATE Complaint SET status='Resolved', resolutionNotes='Feeder fault repaired.' WHERE ticketId=1;
UPDATE Complaint SET status='In Progress', assignedEmployeeId=@emp_kwsc WHERE ticketId=2;

-- Billing runs for Aug and Sep
CALL sp_GenerateMonthlyBills('2026-08-01', NULL, @admin_id, @g, @s, @f);
CALL sp_GenerateMonthlyBills('2026-09-01', NULL, @admin_id, @g, @s, @f);
UPDATE BillingRun SET runAt = '2026-09-02 09:15:00' WHERE billingMonth = '2026-08-01';
UPDATE BillingRun SET runAt = '2026-10-02 09:15:00' WHERE billingMonth = '2026-09-01';

-- Payments: pay August bills via sp_ProcessPayment
SET @u = (SELECT userId FROM Users WHERE cnic='42101-1234567-1');
SET @j = (SELECT JSON_ARRAYAGG(JSON_OBJECT('billId', billId, 'ver', occVersion)) FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-08-01');
SET @a = (SELECT SUM(balanceDue) FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-08-01');
CALL sp_ProcessPayment(@u, @j, @a, 'Card', FALSE, @p, @m);
UPDATE Payment SET paymentDate='2026-09-12 14:20:00' WHERE paymentId=@p;
UPDATE PaymentAllocation SET allocationDate='2026-09-12 14:20:00' WHERE paymentId=@p;

SET @u = (SELECT userId FROM Users WHERE cnic='42101-2345678-2');
SET @j = (SELECT JSON_ARRAYAGG(JSON_OBJECT('billId', billId, 'ver', occVersion)) FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-08-01');
SET @a = (SELECT SUM(balanceDue) FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-08-01');
CALL sp_ProcessPayment(@u, @j, @a, 'JazzCash', FALSE, @p, @m);
UPDATE Payment SET paymentDate='2026-09-18 11:05:00' WHERE paymentId=@p;

SET @u = (SELECT userId FROM Users WHERE cnic='42301-4567890-4');
SET @j = (SELECT JSON_ARRAYAGG(JSON_OBJECT('billId', billId, 'ver', occVersion)) FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-08-01');
SET @a = (SELECT SUM(balanceDue) FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-08-01');
CALL sp_ProcessPayment(@u, @j, @a, 'Bank Transfer', FALSE, @p, @m);
UPDATE Payment SET paymentDate='2026-09-20 16:45:00' WHERE paymentId=@p;

-- Sana pays part of August -> Partially Paid
SET @u = (SELECT userId FROM Users WHERE cnic='42101-3456789-3');
SET @j = (SELECT JSON_ARRAYAGG(JSON_OBJECT('billId', billId, 'ver', occVersion)) FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-08-01');
CALL sp_ProcessPayment(@u, @j, 2000, 'EasyPaisa', FALSE, @p, @m);
UPDATE Payment SET paymentDate='2026-09-25 10:00:00' WHERE paymentId=@p;

-- Maria pays her September water bill only
SET @u = (SELECT userId FROM Users WHERE cnic='42101-1234567-1');
SET @b = (SELECT billId FROM vw_CitizenActiveBills WHERE userId=@u AND billingMonth='2026-09-01' AND utility='Piped Water');
SET @j = (SELECT JSON_ARRAY(JSON_OBJECT('billId', billId, 'ver', occVersion)) FROM Bill WHERE billId=@b);
SET @a = (SELECT balanceDue FROM vw_BillBalance WHERE billId=@b);
CALL sp_ProcessPayment(@u, @j, @a, 'Card', FALSE, @p, @m);
UPDATE Payment SET paymentDate='2026-10-16 12:30:00' WHERE paymentId=@p;
