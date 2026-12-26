pragma Singleton
import QtQuick
import Quickshell
Singleton{
 id:root
 property var owner:null
 signal opening()
 // From the Apple menu, which is no part of a bar: open the first (1) or last (-1) menu of the bar in use.
 signal entered(int direction)
 function close(){const previous=owner;owner=null;if(previous)previous.closeMenus()}
 function claim(item){if(owner!==item){close();owner=item}opening()}
 function release(item){if(owner===item)owner=null}
}
