-- ============================================================================
-- Library Network — Component A
-- 04_seed.sql : hand-written reference rows + generated realistic volume
-- All generated keys are deterministic (modulo arithmetic), so a rebuild from
-- `docker compose down -v` produces exactly the same data.
-- ============================================================================

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------- reference --
INSERT INTO library.branch (branch_id, name, city, address, phones) OVERRIDING SYSTEM VALUE VALUES
 (1, 'Central Constantine', 'Constantine', ROW('12 Rue Didouche', 'Constantine', '25000', 'DZ')::library.address_t, ARRAY['031-11-22-33','0550-11-22-33']),
 (2, 'Algiers Harbour',     'Algiers',     ROW('5 Bd Zighout Youssef', 'Algiers', '16000', 'DZ')::library.address_t, ARRAY['021-44-55-66']),
 (3, 'Oran University',     'Oran',        ROW('9 Ave Ahmed Zabana', 'Oran', '31000', 'DZ')::library.address_t, ARRAY['041-77-88-99','0550-77-88-99']),
 (4, 'Annaba Peninsula',    'Annaba',      ROW('3 Rue Abdelkader', 'Annaba', '23000', 'DZ')::library.address_t, ARRAY['038-22-33-44']),
 (5, 'Tlemcen Heritage',    'Tlemcen',     ROW('7 Bd Imam Boukhari', 'Tlemcen', '13000', 'DZ')::library.address_t, ARRAY['043-66-77-88']);

INSERT INTO library.publisher (publisher_id, name, country_code) OVERRIDING SYSTEM VALUE VALUES
 (1, 'Editions El Hikma', 'DZ'), (2, 'Casbah Publishing', 'DZ'),
 (3, 'CNES Editions', 'DZ'),     (4, 'OPU Algiers', 'DZ'),
 (5, 'Presses Universitaires', 'FR'), (6, 'Springer', 'DE'),
 (7, 'Elsevier', 'NL'),          (8, 'MIT Press', 'US'),
 (9, 'Oxford University Press', 'GB'), (10, 'Éditions du Seuil', 'FR');

INSERT INTO library.category (category_id, name, parent_category_id) OVERRIDING SYSTEM VALUE VALUES
 (1, 'Computer Science', NULL), (2, 'Database Systems', 1), (3, 'Information Retrieval', 1),
 (4, 'Social Sciences', NULL),  (5, 'Library Science', 4), (6, 'Education', 4),
 (7, 'Natural Sciences', NULL), (8, 'Mathematics', 7);

INSERT INTO library.author (author_id, full_name, birth_year) OVERRIDING SYSTEM VALUE VALUES
 (1,'Amina Benali',1978), (2,'Karim Haddad',1965), (3,'Lina Brahimi',1982),
 (4,'Sofiane Meziane',1971), (5,'Yasmine Khelifa',1988), (6,'Mehdi Cherif',1959),
 (7,'Nour Boudiaf',1990), (8,'Rania Zerrouki',1975), (9,'Bilal Mansouri',1968),
 (10,'Sara Amrani',1980), (11,'Walid Guezout',1973), (12,'Imene Lalmi',1986),
 (13,'Abdelkader Nait',1954), (14,'Fatima Zahra Idrisi',1979), (15,'Hocine Ait Ali',1962),
 (16,'Nadia Bensalem',1984), (17,'Rachid Tlemcani',1957), (18,'Djamila Bouzerar',1991),
 (19,'Omar Belkacem',1969), (20,'Meriem Sedrati',1987);

-- ------------------------------------------------- curated bibliographic rows --
INSERT INTO library.title
 (title_id, isbn13, title, subtitle, publisher_id, category_id, published_year, subjects, summary)
OVERRIDING SYSTEM VALUE VALUES
 (1,'9780000000001','Foundations of Database Systems','Theory and Practice',6,2,2021,ARRAY['databases','SQL','normalisation'],'A rigorous introduction to relational design and query processing.'),
 (2,'9780000000002','Advanced PL/pgSQL','Procedural Logic in PostgreSQL',8,2,2022,ARRAY['PostgreSQL','PL/pgSQL','transactions'],'Server-side programming patterns for transactional applications.'),
 (3,'9780000000003','Information Retrieval Essentials','Ranking and Evaluation',9,3,2020,ARRAY['IR','search','ranking'],'Core models for modern search engines.'),
 (4,'9780000000004','The Academic Library Network','Services and Collections',5,5,2019,ARRAY['libraries','cataloguing','services'],'How multi-branch libraries organise shared collections.'),
 (5,'9780000000005','Metadata at Scale','Descriptive Practice',8,5,2023,ARRAY['metadata','cataloguing','XML'],'Metadata quality, schemas and interoperability.'),
 (6,'9780000000006','Document Stores in Practice','MongoDB Design Patterns',6,2,2024,ARRAY['MongoDB','NoSQL','documents'],'Modelling read-heavy catalogues with nested documents.'),
 (7,'9780000000007','Transaction Processing Concepts','Isolation and Recovery',9,2,2018,ARRAY['transactions','isolation','ACID'],'A practical treatment of concurrency control.'),
 (8,'9780000000008','Knowledge Graphs and Libraries','Linked Data for Catalogues',7,3,2022,ARRAY['graphs','linked data','catalogues'],'Graph-based discovery over bibliographic records.'),
 (9,'9780000000009','Research Methods for Information Science','Design and Analysis',4,6,2017,ARRAY['research','methods','statistics'],'Methods for library and information studies.'),
 (10,'9780000000010','Mathematical Foundations of Query Languages','Algebra and Logic',10,8,2020,ARRAY['mathematics','logic','algebra'],'Formal underpinnings of query languages.'),
 (11,'9780000000011','Digital Preservation of Collections','Policies and Workflows',5,5,2021,ARRAY['preservation','archives','policy'],'Keeping digital heritage accessible.'),
 (12,'9780000000012','Object-Relational Databases','Types, Arrays and Inheritance',6,2,2023,ARRAY['PostgreSQL','types','inheritance'],'Bridging relational and object models in PostgreSQL.');

-- -------------------------------------------- generated titles (13 .. 10000) --
WITH cfg AS (
    SELECT ARRAY['Advanced','Applied','Comparative','Digital','Essential','Foundations',
                 'Global','Human','Interactive','Modern','Practical','Relational',
                 'Semantic','Systems','Theoretical']::TEXT[] AS adj,
           ARRAY['Database Systems','Knowledge Management','Information Retrieval',
                 'Data Modeling','Library Science','Distributed Systems','Query Languages',
                 'Digital Archives','Metadata Design','Knowledge Graphs',
                 'Transaction Processing','NoSQL Stores','Object Modeling',
                 'Networked Catalogues','Research Methods']::TEXT[] AS noun,
           ARRAY['databases','cataloguing','IR','metadata','NoSQL','transactions',
                 'PostgreSQL','research']::TEXT[] AS subjects
)
INSERT INTO library.title
 (title_id, isbn13, title, subtitle, publisher_id, category_id, published_year, subjects, summary)
OVERRIDING SYSTEM VALUE
SELECT i,
       '978' || lpad(i::TEXT, 10, '0'),
       adj[((i - 1) % 15) + 1] || ' ' || noun[((i * 7 - 1) % 15) + 1],
       'Volume ' || (((i - 1) / 15) + 1)::TEXT,
       ((i * 3) % 10) + 1,
       ((i * 5) % 8) + 1,
       1995 + ((i * 11) % 30),
       ARRAY[subjects[((i - 1) % 8) + 1], subjects[((i * 3) % 8) + 1]],
       'Reference work on ' || lower(subjects[((i - 1) % 8) + 1]) ||
       ', prepared for the library network catalogue.'
FROM generate_series(13, 10000) AS i
CROSS JOIN cfg;

INSERT INTO library.title_author (title_id, author_id, contribution_role)
SELECT i, ((i - 1) % 20) + 1, 'author'
FROM generate_series(1, 10000) AS i;

INSERT INTO library.title_author (title_id, author_id, contribution_role)
SELECT i, ((i + 4) % 20) + 1, 'editor'
FROM generate_series(1, 10000) AS i
WHERE i % 3 = 0 AND ((i + 4) % 20) + 1 <> ((i - 1) % 20) + 1;

WITH cfg AS (
    SELECT ARRAY['hardcover','paperback','ebook','audiobook']::TEXT[] AS fmts
)
INSERT INTO library.edition
 (edition_id, title_id, edition_no, format, language, pages, released_on)
OVERRIDING SYSTEM VALUE
SELECT (t.i - 1) * 3 + e.n,
       t.i,
       e.n,
       fmts[((e.n + t.i) % 4) + 1],
       CASE WHEN t.i % 4 = 0 THEN 'fr' ELSE 'en' END,
       120 + ((t.i * 13 + e.n * 17) % 900),
       DATE '1995-01-01' + ((t.i * 11 + e.n * 97) % 9000)
FROM generate_series(1, 10000) AS t(i)
CROSS JOIN generate_series(1, 1 + (t.i % 3)) AS e(n)
CROSS JOIN cfg;

-- ----------------------------------------------- physical copies: 30,000 ------
INSERT INTO library.copy
 (copy_id, title_id, branch_id, barcode, acquired_on, shelf_code, status)
OVERRIDING SYSTEM VALUE
SELECT i,
       ((i - 1) % 10000) + 1,
       ((i - 1) % 5) + 1,
       'BC-' || lpad(i::TEXT, 6, '0'),
       DATE '2018-01-01' + ((i * 13) % 2500),
       chr(65 + ((i - 1) % 5)) || '-' || lpad((((i * 7) % 80) + 10)::TEXT, 2, '0'),
       'available'
FROM generate_series(1, 30000) AS i;

-- -------------------------------------------------------- members: 2,000 ------
WITH cfg AS (
    SELECT ARRAY['Amina','Karim','Lina','Sofiane','Yasmine','Mehdi','Nour','Rania',
                 'Bilal','Sara','Walid','Imene','Omar','Djamila','Hocine','Nadia']::TEXT[] AS firsts,
           ARRAY['Benali','Haddad','Brahimi','Meziane','Khelifa','Cherif','Boudiaf',
                 'Zerrouki','Mansouri','Amrani','Guezout','Lalmi','Nait','Idrisi',
                 'Ait Ali','Sedrati']::TEXT[] AS lasts,
           ARRAY['Constantine','Algiers','Oran','Annaba','Tlemcen']::TEXT[] AS cities
)
INSERT INTO library.member
 (member_id, full_name, email, phones, address, joined_on, status, max_loans, home_branch_id)
OVERRIDING SYSTEM VALUE
SELECT i,
       firsts[((i - 1) % 16) + 1] || ' ' || lasts[((i * 5 - 1) % 16) + 1],
       'member' || i || '@library.dz',
       ARRAY['0550-' || lpad((100000 + i)::TEXT, 6, '0')],
       ROW('Rue ' || i, cities[((i - 1) % 5) + 1],
           lpad((13000 + (i % 12) * 1000)::TEXT, 5, '0'), 'DZ')::library.address_t,
       DATE '2019-01-01' + ((i * 17) % 2000),
       CASE WHEN i % 37 = 0 THEN 'suspended' ELSE 'active' END,
       3 + (i % 5),
       ((i - 1) % 5) + 1
FROM generate_series(1, 2000) AS i
CROSS JOIN cfg;

-- ---------------------------------------------- 50,000 completed loans --------
INSERT INTO library.loan
 (loan_id, member_id, copy_id, borrowed_on, due_on, returned_on, status)
OVERRIDING SYSTEM VALUE
SELECT i,
       ((i * 17) % 2000) + 1,
       ((i * 29) % 30000) + 1,
       TIMESTAMPTZ '2025-01-01 08:00:00+00'
           + ((i * 11) % 300) * INTERVAL '1 day'
           + ((i % 8) * INTERVAL '1 hour'),
       TIMESTAMPTZ '2025-01-01 08:00:00+00'
           + ((i * 11) % 300) * INTERVAL '1 day'
           + ((i % 8) * INTERVAL '1 hour')
           + INTERVAL '14 days',
       TIMESTAMPTZ '2025-01-01 08:00:00+00'
           + ((i * 11) % 300) * INTERVAL '1 day'
           + ((i % 8) * INTERVAL '1 hour')
           + ((i % 12) + 1) * INTERVAL '1 day',
       'returned'
FROM generate_series(1, 50000) AS i;

-- ------------------------------------------- 6,000 currently open loans -------
INSERT INTO library.loan
 (loan_id, member_id, copy_id, borrowed_on, due_on, status)
OVERRIDING SYSTEM VALUE
SELECT 50000 + s.rn::BIGINT,
       ((s.rn * 13) % 2000) + 1,
       s.copy_id,
       now() - ((s.rn % 11) * INTERVAL '1 day'),
       now() - ((s.rn % 11) * INTERVAL '1 day')
           + ((3 + (s.rn % 5)) * INTERVAL '1 day'),
       'active'
FROM (
    SELECT c.copy_id, row_number() OVER (ORDER BY c.copy_id) AS rn
    FROM library.copy c
    WHERE c.status = 'available' AND c.copy_id % 25 IN (0, 1, 2, 3, 4)
    LIMIT 6000
) AS s;

UPDATE library.copy
SET status = 'on_loan'
WHERE copy_id IN (SELECT copy_id FROM library.loan WHERE status = 'active');

-- --------------------------------------------------------- reservations -------
INSERT INTO library.reservation
 (reservation_id, member_id, title_id, branch_id, placed_on, expires_on, status)
OVERRIDING SYSTEM VALUE
SELECT i, i, ((i * 7) % 10000) + 1, ((i - 1) % 5) + 1,
       now() - (i % 5) * INTERVAL '1 day',
       now() + (3 + i % 7) * INTERVAL '1 day',
       'pending'
FROM generate_series(1, 100) AS i;

-- ----------------------------------------------------------------- fines ------
INSERT INTO library.fine (fine_id, loan_id, amount, issued_on, paid_on)
OVERRIDING SYSTEM VALUE
SELECT i,
       i * 1000,
       200.00 * (1 + (i % 4)),
       TIMESTAMPTZ '2025-06-01 10:00:00+00' + i * INTERVAL '1 hour',
       CASE WHEN i % 2 = 0
            THEN TIMESTAMPTZ '2025-07-01 10:00:00+00' + i * INTERVAL '1 hour'
            ELSE NULL END
FROM generate_series(1, 40) AS i;

-- ------------------------------------------- restore identity sequences -------
SELECT setval(pg_get_serial_sequence('library.branch','branch_id'),     (SELECT max(branch_id) FROM library.branch));
SELECT setval(pg_get_serial_sequence('library.publisher','publisher_id'),(SELECT max(publisher_id) FROM library.publisher));
SELECT setval(pg_get_serial_sequence('library.category','category_id'), (SELECT max(category_id) FROM library.category));
SELECT setval(pg_get_serial_sequence('library.author','author_id'),     (SELECT max(author_id) FROM library.author));
SELECT setval(pg_get_serial_sequence('library.title','title_id'),       (SELECT max(title_id) FROM library.title));
SELECT setval(pg_get_serial_sequence('library.edition','edition_id'),   (SELECT max(edition_id) FROM library.edition));
SELECT setval(pg_get_serial_sequence('library.copy','copy_id'),         (SELECT max(copy_id) FROM library.copy));
SELECT setval(pg_get_serial_sequence('library.member','member_id'),     (SELECT max(member_id) FROM library.member));
SELECT setval(pg_get_serial_sequence('library.loan','loan_id'),         (SELECT max(loan_id) FROM library.loan));
SELECT setval(pg_get_serial_sequence('library.reservation','reservation_id'), (SELECT max(reservation_id) FROM library.reservation));
SELECT setval(pg_get_serial_sequence('library.fine','fine_id'),         (SELECT max(fine_id) FROM library.fine));

REFRESH MATERIALIZED VIEW library.mv_branch_stats;

SELECT 'Seed loaded: 5 branches, 10000 titles, 30000 copies, 2000 members, '
       || (SELECT count(*) FROM library.loan) || ' loans' AS status;
