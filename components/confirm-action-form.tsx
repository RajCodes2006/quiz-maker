"use client";
import type {ReactNode} from "react";
type Props={action:(formData:FormData)=>void;confirmation:string;buttonLabel:string;children:ReactNode};
export default function ConfirmActionForm({action,confirmation,buttonLabel,children}:Props){
 return <form action={action} onSubmit={(event)=>{if(!window.confirm(confirmation))event.preventDefault();}} style={{marginTop:10}}>
 {children}<button className="button button-quiet button-small" type="submit" aria-label={buttonLabel}>{buttonLabel}</button></form>;
}
