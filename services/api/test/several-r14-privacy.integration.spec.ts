import { privacyMatrix } from './support/privacy-matrix';
const paths=['/families/:familyId/picture'];
privacyMatrix(0,1,false,paths);
privacyMatrix(0,1,true,paths);
