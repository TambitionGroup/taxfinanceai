// What a page of the CPA is for, for the user of a CPA (R-219; TFAI-DEC-NEXT-006): the whole program can be read, and what the user has no right to is grey.
// The page is described and holds no record, no figure and no control; K3 refuses its data as well.
import { icon } from './look.js';

// [title, what it is for, its parts]
const OUTLINE = {
  clients: ['Companies and clients', 'Here the CPA adds companies and the one user of each.', ['Add a company', 'Google account, language and hours per month of the user', 'Close and reopen an access']],
  overview: ['Overview', 'Here the CPA sees all companies on one page, the next year-end first.', ['Year to finish', 'Missing statements, open questions and letters of the CRA', 'Next date of the CRA']],
  aiuse: ['AI use', 'Here the CPA sees what the AI costs and how much of the monthly amount is left.', ['Amount of the month and its use', 'Share of each company', 'Own key of an AI service']],
  tasks: ['AI tasks', 'Here the CPA has the AI work through a fiscal year step by step.', ['Read the documents', 'Compare statements, invoices and reports', 'Prepare the papers of the year']],
  reset: ['Reset, archive or delete', 'Here the CPA archives a company or deletes its records after the time the law requires.', ['Reset the records', 'Archive the company', 'Delete the company']],
  review: ['Review of the invoices', 'Here the CPA looks at each invoice beside its original and accepts, corrects or rejects it.', ['Original and figures side by side', 'Points that the check found', 'Reason of a correction']],
  wave: ['Import the year', 'Here the CPA takes over a whole fiscal year at once.', ['Statements, invoices and reports of the year', 'Papers of a year that was already filed', 'What is still missing']],
};
export const outlineLabels = () => Object.values(OUTLINE).flatMap(([title, says, parts]) => [title, says, ...parts]);
export const outlineTitle = (name) => OUTLINE[name][0];
export const outlineHtml = (name) => `<p class="notice">This page is for the CPA.</p><section class="panel outline" aria-disabled="true"><p>${OUTLINE[name][1]}</p><ul>${OUTLINE[name][2].map((x) => `<li>${x}</li>`).join('')}</ul></section><p><a class="button" href="/app/">${icon('home')}Home</a></p>`;
