// ============================================================================
// Library Network — Component B
// 01_catalog.js : native MongoDB catalogue (one document per bibliographic work)
// Executed automatically by mongosh on first start of library-network-mongo.
// The 10,000 documents mirror library.title / edition / copy in PostgreSQL via
// sqlTitleId and workKey; the shape is deliberately NOT a copy of SQL tables.
// ============================================================================

const cat = db.getSiblingDB('library_catalog');
cat.titles.drop();
cat.catalog_meta.drop();

const branches = [
  { branchId: 1, name: 'Central Constantine', city: 'Constantine' },
  { branchId: 2, name: 'Algiers Harbour',     city: 'Algiers' },
  { branchId: 3, name: 'Oran University',     city: 'Oran' },
  { branchId: 4, name: 'Annaba Peninsula',    city: 'Annaba' },
  { branchId: 5, name: 'Tlemcen Heritage',    city: 'Tlemcen' }
];

// The author/title vocabulary is identical to the PostgreSQL seed so that
// sqlTitleId and authorId refer to the same real-world entities in both stores.
const authors = ['Amina Benali','Karim Haddad','Lina Brahimi','Sofiane Meziane',
  'Yasmine Khelifa','Mehdi Cherif','Nour Boudiaf','Rania Zerrouki','Bilal Mansouri',
  'Sara Amrani','Walid Guezout','Imene Lalmi','Abdelkader Nait','Fatima Zahra Idrisi',
  'Hocine Ait Ali','Nadia Bensalem','Rachid Tlemcani','Djamila Bouzerar',
  'Omar Belkacem','Meriem Sedrati'];
const adjectives = ['Advanced','Applied','Comparative','Digital','Essential','Foundations',
  'Global','Human','Interactive','Modern','Practical','Relational','Semantic','Systems',
  'Theoretical'];
const nouns = ['Database Systems','Knowledge Management','Information Retrieval',
  'Data Modeling','Library Science','Distributed Systems','Query Languages',
  'Digital Archives','Metadata Design','Knowledge Graphs','Transaction Processing',
  'NoSQL Stores','Object Modeling','Networked Catalogues','Research Methods'];
const subjects = ['databases','cataloguing','IR','metadata','NoSQL','transactions',
  'PostgreSQL','research'];
const publishers = ['Editions El Hikma','Casbah Publishing','CNES Editions','OPU Algiers',
  'Presses Universitaires','Springer','Elsevier','MIT Press','Oxford University Press',
  'Éditions du Seuil'];
const formats = ['hardcover','paperback','ebook','audiobook'];
const summaryWords = ['bibliographic','catalogue','network','query','collection','index',
  'metadata','access','record','discovery'];
const curated = [
  ['Foundations of Database Systems', ['databases','SQL','normalisation']],
  ['Advanced PL/pgSQL', ['PostgreSQL','PL/pgSQL','transactions']],
  ['Information Retrieval Essentials', ['IR','search','ranking']],
  ['The Academic Library Network', ['libraries','cataloguing','services']],
  ['Metadata at Scale', ['metadata','cataloguing','XML']],
  ['Document Stores in Practice', ['MongoDB','NoSQL','documents']],
  ['Transaction Processing Concepts', ['transactions','isolation','ACID']],
  ['Knowledge Graphs and Libraries', ['graphs','linked data','catalogues']],
  ['Research Methods for Information Science', ['research','methods','statistics']],
  ['Mathematical Foundations of Query Languages', ['mathematics','logic','algebra']],
  ['Digital Preservation of Collections', ['preservation','archives','policy']],
  ['Object-Relational Databases', ['PostgreSQL','types','inheritance']]
];

const docs = [];
for (let i = 1; i <= 10000; i++) {
  const editionCount = 1 + (i % 3);
  const editions = [];
  for (let e = 1; e <= editionCount; e++) {
    editions.push({
      editionNo: e,
      format: formats[(e + i) % formats.length],
      language: i % 4 === 0 ? 'fr' : 'en',
      pages: 120 + ((i * 13 + e * 17) % 900),
      releasedOn: new Date(Date.UTC(1995 + (i % 28), (e * 3) % 12, 1 + (i % 27)))
    });
  }

  // PostgreSQL assigns three copies per title (copy ids 3*i-2 .. 3*i) and the
  // 1,200 open loans fall on copy ids whose value modulo 25 is 0..4.  Deriving
  // the snapshot from the same rule keeps both stores describing one network.
  const holdingMap = {};
  let availableTotal = 0;
  for (let c = 3 * i - 2; c <= 3 * i; c++) {
    const b = ((c - 1) % 5) + 1;
    if (!holdingMap[b]) {
      holdingMap[b] = { branchId: b, name: branches[b - 1].name,
                        city: branches[b - 1].city, copies: 0, availableCopies: 0 };
    }
    holdingMap[b].copies++;
    if (c % 25 > 4) {
      holdingMap[b].availableCopies++;
      availableTotal++;
    }
  }

  const reviews = [];
  const reviewCount = i % 4;
  for (let r = 0; r < reviewCount; r++) {
    reviews.push({
      memberId: ((i * 17 + r * 31) % 2000) + 1,
      rating: 2 + ((i + r) % 4),
      comment: summaryWords[(i + r) % summaryWords.length] + ' collection note',
      reviewedOn: new Date(Date.UTC(2025, (i + r) % 12, 1 + ((i * 3) % 27)))
    });
  }

  const generatedSubjects = [subjects[(i - 1) % 8], subjects[(i * 3) % 8]];
  const titleLabels = i <= curated.length ? curated[i - 1] : null;
  const subjectDocs = (titleLabels ? titleLabels[1] : generatedSubjects).map(
      (label, n) => ({ scheme: 'local', code: 'S' + (n + 1), label: label }));

  docs.push({
    _id: i,
    sqlTitleId: i,
    workKey: 'LIB-T-' + String(i).padStart(5, '0'),
    title: titleLabels ? titleLabels[0]
                       : adjectives[(i - 1) % adjectives.length] + ' ' +
                         nouns[(i * 7 - 1) % nouns.length],

    subtitle: 'Volume ' + (Math.floor((i - 1) / 10) + 1),
    isbn13: '978' + String(i).padStart(10, '0'),
    summary: 'A ' + summaryWords[i % summaryWords.length] +
             ' reference for the shared library network.',
    authors: [
      { authorId: ((i - 1) % 20) + 1, name: authors[(i - 1) % 20], role: 'author' }
    ].concat(i % 3 === 0 ? [
      { authorId: ((i + 4) % 20) + 1, name: authors[(i + 4) % 20], role: 'editor' }
    ] : []),
    publication: {
      publisher: publishers[(i * 3) % publishers.length],
      country: 'DZ',
      year: 1995 + ((i * 11) % 30),
      language: i % 4 === 0 ? 'fr' : 'en'
    },
    subjects: subjectDocs,
    editions: editions,
    holdings: {
      totalCopies: 3,
      totalAvailable: availableTotal,
      lastSynced: new Date(Date.UTC(2026, 10, 29)),
      branches: Object.keys(holdingMap).sort((a, b) => a - b).map(k => holdingMap[k])
    },
    reviews: reviews,
    metrics: {
      loansLastYear: 3 + ((i * 13) % 60),
      reservations: i % 7
    }
  });
  if (docs.length === 2000) {
    cat.titles.insertMany(docs);
    docs.length = 0;
  }
}

if (docs.length > 0) {
  cat.titles.insertMany(docs);
}

cat.titles.createIndex({ workKey: 1 }, { unique: true });
cat.titles.createIndex({ title: 'text', subtitle: 'text', summary: 'text' });
cat.titles.createIndex({ 'authors.name': 1 });
cat.titles.createIndex({ 'subjects.label': 1 });
cat.titles.createIndex({ 'holdings.branches.branchId': 1,
                         'holdings.branches.availableCopies': 1 });
cat.titles.createIndex({ 'editions.format': 1 });

cat.catalog_meta.insertOne({
  _id: 'catalog-info',
  domain: 'Library Network',
  source: 'PostgreSQL library.title / library.edition / library.copy',
  linkField: 'sqlTitleId',
  documentCount: cat.titles.countDocuments(),
  model: 'one catalogue document per work; editions, holdings and reviews embedded'
});

print('MongoDB catalogue loaded: ' + cat.titles.countDocuments() +
      ' documents, ' + cat.titles.getIndexes().length + ' indexes.');
