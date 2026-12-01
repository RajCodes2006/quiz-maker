import {createHash} from "node:crypto";
export function slugifySubjectName(name:string):string{
 const slug=name.normalize("NFKD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[^a-z0-9]+/g,"-").replace(/^-+|-+$/g,"").slice(0,72).replace(/-+$/g,"");
 if(slug)return slug;
 return "subject-"+createHash("sha256").update(name.normalize("NFKC").trim().toLowerCase()).digest("hex").slice(0,12);
}
