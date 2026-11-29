// ============================================================================
// Library Network — Component B
// Eight representative operations against the MongoDB catalogue.
// Run: docker exec -i library-network-mongo mongosh -u student -p student \
//        < mongo/queries/01_catalog_queries.js
// ============================================================================

const cat = db.getSiblingDB('library_catalog');

function show(label, value) {
  print('\n===== ' + label + ' =====');
  printjson(value);
}

// Q1 -- Available copies of a subject at one branch (nested array + $elemMatch
//       in the match, $filter in the projection to keep only that branch).
show('Q1 available databases titles in Central Constantine (branch 1)',
  cat.titles.aggregate([
    { $match: {
        'subjects.label': 'databases',
        'holdings.branches': { $elemMatch: { branchId: 1, availableCopies: { $gt: 0 } } }
    } },
    { $limit: 3 },
    { $project: {
        _id: 0, title: 1, isbn13: 1, 'authors.name': 1,
        branch1: { $filter: {
            input: '$holdings.branches', as: 'b',
            cond: { $eq: ['$$b.branchId', 1] }
        } }
    } }
  ]).toArray());

// Q2 -- Text search over title, subtitle and summary (text index).
show('Q2 text search "Database" (first 3)',
  cat.titles.find(
    { $text: { $search: 'Database' } },
    { _id: 0, title: 1, score: { $meta: 'textScore' } }
  ).sort({ score: { $meta: 'textScore' } }).limit(3).toArray());

// Q3 -- Query inside an embedded author document.
show('Q3 works by the embedded author Amina Benali',
  cat.titles.find(
    { 'authors.name': 'Amina Benali' },
    { _id: 0, sqlTitleId: 1, title: 1, 'authors.$': 1 }
  ).limit(3).toArray());

// Q4 -- Query inside an array of embedded edition documents.
show('Q4 English ebook editions of the first 3 works',
  cat.titles.find({
    'editions.format': 'ebook',
    'publication.language': 'en'
  }, {
    _id: 0, title: 1, 'publication.year': 1, 'editions.$': 1
  }).limit(3).toArray());

// Q5 -- Embedded reviews: highly rated works.
show('Q5 works with at least one rating >= 4 (first 3)',
  cat.titles.find(
    { 'reviews.rating': { $gte: 4 } },
    { _id: 0, title: 1, reviews: 1 }
  ).limit(3).toArray());

// Q6 -- Atomic availability decrement with arrayFilters (real write operation).
const before = cat.titles.findOne({ _id: 16 }, { 'holdings.totalAvailable': 1, 'holdings.branches': 1 });
const upd = cat.titles.updateOne(
  { _id: 16, 'holdings.branches': { $elemMatch: { branchId: 1, availableCopies: { $gt: 0 } } } },
  { $inc: { 'holdings.branches.$[br].availableCopies': -1, 'holdings.totalAvailable': -1 } },
  { arrayFilters: [{ 'br.branchId': 1 }] }
);
const after = cat.titles.findOne({ _id: 16 }, { 'holdings.totalAvailable': 1, 'holdings.branches': 1 });
show('Q6 decrement branch-1 availability of work 16',
  { matchedCount: upd.matchedCount, modifiedCount: upd.modifiedCount,
    before: before.holdings, after: after.holdings });
// Restore so the seed stays reproducible for later runs.
cat.titles.updateOne(
  { _id: 16, 'holdings.branches': { $elemMatch: { branchId: 1, availableCopies: { $lt: before.holdings.branches.find(b => b.branchId === 1).copies } } } },
  { $inc: { 'holdings.branches.$[br].availableCopies': 1, 'holdings.totalAvailable': 1 } },
  { arrayFilters: [{ 'br.branchId': 1 }] }
);

// Q7 -- Aggregation 1: availability rolled up per branch.
show('Q7 aggregation: copies vs available copies per branch',
  cat.titles.aggregate([
    { $unwind: '$holdings.branches' },
    { $group: {
        _id: { branchId: '$holdings.branches.branchId', name: '$holdings.branches.name' },
        titlesHeld: { $sum: 1 },
        copies: { $sum: '$holdings.branches.copies' },
        available: { $sum: '$holdings.branches.availableCopies' }
    } },
    { $sort: { '_id.branchId': 1 } }
  ]).toArray());

// Q8 -- Aggregation 2: mean reader rating per subject label.
show('Q8 aggregation: average review rating per subject',
  cat.titles.aggregate([
    { $unwind: '$subjects' },
    { $unwind: '$reviews' },
    { $group: {
        _id: '$subjects.label',
        reviews: { $sum: 1 },
        avgRating: { $avg: '$reviews.rating' }
    } },
    { $sort: { avgRating: -1, _id: 1 } }
  ]).toArray());

// Q9 -- Aggregation 3: hottest works using a computed field.
show('Q9 aggregation: five works with most loans last year',
  cat.titles.aggregate([
    { $addFields: { demand: '$metrics.loansLastYear' } },
    { $sort: { demand: -1, _id: 1 } },
    { $limit: 5 },
    { $project: { _id: 0, workKey: 1, title: 1, demand: 1,
                  available: '$holdings.totalAvailable' } }
  ]).toArray());

print('\nComponent B verification finished.');
